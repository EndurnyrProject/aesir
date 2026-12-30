defmodule Aesir.CharServer do
  @moduledoc """
  QUIC connection handler for the Character server.

  Implements the `Aesir.Commons.Network.QuicConnection` behaviour: handles the
  Control-channel handshake (`Hello`/`HelloAck`) and the entry flow
  (`SessionAuth` -> `CharList`/`CharAuthFailed`), reusing the existing character
  and distributed-session machinery.
  """
  @behaviour Aesir.Commons.Network.QuicConnection

  require Logger

  alias Aesir.CharServer.CharacterMapper
  alias Aesir.CharServer.Characters
  alias Aesir.CharServer.CharacterSession
  alias Aesir.CharServer.Config.ServerInfo
  alias Aesir.Commons.Cluster
  alias Aesir.Commons.GameMode, as: CommonsGameMode
  alias Aesir.Commons.LoginCities
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.CharAuthFailed
  alias Aesir.Net.CharCreated
  alias Aesir.Net.CharCreateFailed
  alias Aesir.Net.CharList
  alias Aesir.Net.CharListRefresh
  alias Aesir.Net.CreateChar
  alias Aesir.Net.DeleteCharAck
  alias Aesir.Net.DeleteCharRequest
  alias Aesir.Net.Hello
  alias Aesir.Net.HelloAck
  alias Aesir.Net.SelectChar
  alias Aesir.Net.SessionAuth
  alias Aesir.Net.ZoneServerInfo
  alias Aesir.Repo

  # Character slots exposed to the client. Aesir has no VIP/billing tiers, so
  # normal/producible/valid all equal this. The client renders max(@max_chars/3, 1)
  # pages of 3 slots; the cap matches rAthena's for the latest packet version.
  @max_chars 15
  @protocol_version 1

  # Close the connection after this many failed SessionAuth attempts so a single
  # connection can't be used to brute-force/guess session credentials.
  @max_auth_failures 5

  @jail_map "sec_pri"

  @impl true
  def handle_message(%Hello{protocol_version: version}, :control, session_data) do
    if version != @protocol_version do
      Logger.warning("Client protocol version #{version} does not match #{@protocol_version}")
    end

    response = %HelloAck{
      protocol_version: @protocol_version,
      accepted: version == @protocol_version,
      mode: CommonsGameMode.proto_enum(CommonsGameMode.mode())
    }

    {:ok, session_data, [{:hello_ack, response}]}
  end

  def handle_message(
        %SessionAuth{
          account_id: account_id,
          login_id1: login_id1,
          login_id2: login_id2,
          sex: sex
        },
        :control,
        session_data
      ) do
    Logger.debug("Character list requested for account: #{account_id}")

    with {:ok, updated_session} <-
           CharacterSession.validate_character_session(account_id, login_id1, login_id2, sex),
         {:ok, characters} <- Characters.list_characters(account_id, updated_session) do
      {:ok, updated_session, [{:char_list, build_char_list(account_id, characters)}]}
    else
      {:error, reason} when reason in [:invalid_credentials, :session_not_found] ->
        Logger.warning("Session validation failed for account #{account_id}: #{reason}")
        auth_failure_response(session_data)

      {:error, reason} ->
        Logger.error("Failed to get characters for account #{account_id}: #{inspect(reason)}")
        {:ok, session_data, [{:char_auth_failed, %CharAuthFailed{reason: 0}}]}
    end
  end

  def handle_message(%SelectChar{slot: slot}, :control, session_data) do
    with {:ok, account_id} <- authenticated_account(session_data),
         {:ok, character} <- Characters.select_character(account_id, slot),
         {:ok, character, zone_server} <- login_destination(character, ServerInfo.cluster_id()),
         {:ok, updated_session} <-
           CharacterSession.update_session_for_character_selection(session_data, character),
         {:ok, zone_token} <- SessionManager.issue_zone_token(account_id, character.id) do
      response = %ZoneServerInfo{
        char_id: character.id,
        map_name: character.last_map,
        ip: ip_to_string(zone_server.ip),
        port: zone_server.port,
        auth_token: zone_token
      }

      Metrics.entry(:character_select, :success)
      {:ok, updated_session, [{:zone_server_info, response}]}
    else
      :error ->
        Metrics.entry(:character_select, :rejected)
        Logger.warning("Rejected unauthenticated SelectChar")
        {:ok, session_data, [{:char_auth_failed, %CharAuthFailed{reason: 0}}]}

      {:error, :map_unavailable} ->
        Metrics.entry(:character_select, :error)
        Logger.error("Character selection failed: no zone servers available")
        {:ok, session_data}

      {:error, reason} ->
        outcome = if reason == :character_not_found, do: :rejected, else: :error
        Metrics.entry(:character_select, outcome)
        Logger.error("Character selection failed: #{inspect(reason)}")
        {:ok, session_data}
    end
  end

  def handle_message(
        %CreateChar{
          name: name,
          slot: slot,
          hair_color: hair_color,
          hair_style: hair_style,
          starting_job: starting_job,
          sex: sex
        },
        :control,
        session_data
      ) do
    char_data = %{
      name: name,
      slot: slot,
      stats: %{str: 1, agi: 1, vit: 1, int: 1, dex: 1, luk: 1},
      hair: hair_style,
      hair_color: hair_color,
      starting_job: starting_job,
      sex: sex
    }

    with {:ok, account_id} <- authenticated_account(session_data),
         {:ok, character} <- Characters.create_character(account_id, char_data) do
      {:ok, session_data,
       [{:char_created, %CharCreated{character: CharacterMapper.to_proto(character)}}]}
    else
      :error ->
        Logger.warning("Rejected unauthenticated CreateChar")

        {:ok, session_data,
         [
           {:char_create_failed,
            %CharCreateFailed{reason_code: creation_error_code(:account_banned)}}
         ]}

      {:error, reason} ->
        {:ok, session_data,
         [{:char_create_failed, %CharCreateFailed{reason_code: creation_error_code(reason)}}]}
    end
  end

  def handle_message(%DeleteCharRequest{char_id: char_id}, :control, session_data) do
    Logger.debug("Character deletion requested for ID: #{char_id}")

    with {:ok, account_id} <- authenticated_account(session_data),
         {:ok, delete_unix} <- Characters.request_character_deletion(char_id, account_id) do
      ack = %DeleteCharAck{char_id: char_id, result: 0, delete_date: delete_unix}
      {:ok, session_data, [{:delete_char_ack, ack}]}
    else
      :error ->
        Logger.warning("Rejected unauthenticated DeleteCharRequest")
        {:ok, session_data, [{:char_auth_failed, %CharAuthFailed{reason: 0}}]}

      {:error, err} ->
        ack = %DeleteCharAck{char_id: char_id, result: delete_error_code(err), delete_date: 0}
        {:ok, session_data, [{:delete_char_ack, ack}]}
    end
  end

  def handle_message(%CharListRefresh{}, :control, session_data) do
    with {:ok, account_id} <- authenticated_account(session_data),
         {:ok, characters} <- Characters.list_characters(account_id, session_data) do
      {:ok, session_data, [{:char_list, build_char_list(account_id, characters)}]}
    else
      :error ->
        Logger.warning("Rejected unauthenticated CharListRefresh")
        {:ok, session_data, [{:char_auth_failed, %CharAuthFailed{reason: 0}}]}

      {:error, reason} ->
        Logger.error(
          "Failed to refresh character list for account #{session_data[:account_id]}: #{inspect(reason)}"
        )

        {:ok, session_data, [{:char_list, build_char_list(session_data[:account_id], [])}]}
    end
  end

  def handle_message(message, channel, session_data) do
    Logger.warning("Unhandled #{inspect(message.__struct__)} on #{channel} channel")
    {:ok, session_data}
  end

  @spec authenticated_account(map()) :: {:ok, non_neg_integer()} | :error
  defp authenticated_account(%{account_id: account_id}) when is_integer(account_id),
    do: {:ok, account_id}

  defp authenticated_account(_session_data), do: :error

  @spec auth_failure_response(map()) ::
          {:ok, map(), [{:char_auth_failed, CharAuthFailed.t()}]}
          | {:error, :too_many_auth_failures}
  defp auth_failure_response(session_data) do
    failures = Map.get(session_data, :auth_failures, 0) + 1

    if failures >= @max_auth_failures do
      {:error, :too_many_auth_failures}
    else
      {:ok, Map.put(session_data, :auth_failures, failures),
       [{:char_auth_failed, %CharAuthFailed{reason: 0}}]}
    end
  end

  @spec build_char_list(non_neg_integer(), [Aesir.Commons.Models.Character.t()]) :: CharList.t()
  defp build_char_list(account_id, characters) do
    %CharList{
      account_id: account_id,
      normal_slots: @max_chars,
      premium_slots: 0,
      billing_slots: 0,
      producible_slots: @max_chars,
      valid_slots: @max_chars,
      page_count: max(div(@max_chars, 3), 1),
      pincode_enabled: false,
      characters: Enum.map(characters, &CharacterMapper.to_proto/1)
    }
  end

  defp ip_to_string(ip) when is_tuple(ip), do: ip |> :inet.ntoa() |> List.to_string()
  defp ip_to_string(ip) when is_binary(ip), do: ip

  defp login_destination(character, cluster_id) do
    points = [
      login_point(character, cluster_id) | LoginCities.points(CommonsGameMode.mode())
    ]

    destination =
      Enum.find_value(points, {:error, :map_unavailable}, fn {map, _, _} = point ->
        case map_zone(cluster_id, map) do
          {:ok, zone} -> {:ok, point, zone}
          {:error, :map_unavailable} -> nil
        end
      end)

    with {:ok, point, zone} <- destination,
         {:ok, character} <- persist_login_point(character, point) do
      {:ok, character, zone}
    end
  end

  # The last point can be on a `nosave` map when the map gained the flag since
  # the logout, or when the save is older than the rule. A jailed player stays.
  defp login_point(%{last_map: map} = character, cluster_id) do
    if map != @jail_map and Cluster.nosave?(cluster_id, map) and
         match?({:ok, _}, map_zone(cluster_id, map)),
       do: {character.save_map, character.save_x, character.save_y},
       else: {map, character.last_x, character.last_y}
  end

  defp persist_login_point(%{last_map: map, last_x: x, last_y: y} = character, {map, x, y}),
    do: {:ok, character}

  defp persist_login_point(character, {map, x, y}) do
    with {:ok, character} <-
           character
           |> Ecto.Changeset.change(last_map: map, last_x: x, last_y: y)
           |> Repo.update(stale_error_field: :last_map) do
      SessionManager.update_character_location(character.id, character.account_id, map, {x, y})
      {:ok, character}
    end
  end

  defp map_zone(cluster_id, map) do
    case Cluster.map_node(cluster_id, map) do
      nil -> {:error, :map_unavailable}
      owner -> Cluster.online_zone(cluster_id, owner)
    end
  end

  defp delete_error_code(:database_error), do: 1
  defp delete_error_code(:not_found), do: 2
  defp delete_error_code(:already_deleting), do: 3
  defp delete_error_code(:cannot_delete), do: 4
  defp delete_error_code(_), do: 1

  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  defp creation_error_code(reason) do
    case reason do
      :name_taken -> 0
      :name_too_short -> 1
      :name_too_long -> 1
      :name_invalid_chars -> 1
      :name_forbidden -> 1
      :name_required -> 1
      :stats_invalid_total -> 2
      :stats_out_of_range -> 2
      :slot_taken -> 3
      :invalid_slot -> 3
      :character_slots_full -> 3
      :account_banned -> 4
      :account_not_confirmed -> 4
      :account_suspended -> 4
      _ -> 4
    end
  end
end
