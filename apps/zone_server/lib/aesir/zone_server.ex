defmodule Aesir.ZoneServer do
  @moduledoc """
    QUIC connection handler for the Zone Server (Map Server).

    Implements the `Aesir.Commons.Network.QuicConnection` behaviour: handles the
    Control-channel handshake (`Hello`/`HelloAck`), the entry/auth flow
    (`SessionAuth` -> log out a live session of the character -> load character ->
    start player -> `EnterAck`)

    A player that comes from another zone node is not loaded: its zone token names
    the session that holds it, and the one started here takes it over from there.
  """
  @behaviour Aesir.Commons.Network.QuicConnection

  require Logger

  alias Aesir.Commons.GameMode, as: CommonsGameMode
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.SessionManager
  alias Aesir.Commons.Utils.ServerTick
  alias Aesir.Net.EnterAck
  alias Aesir.Net.Hello
  alias Aesir.Net.HelloAck
  alias Aesir.Net.HomunculusRequest
  alias Aesir.Net.HomunculusResult
  alias Aesir.Net.PetRequest
  alias Aesir.Net.PetResult
  alias Aesir.Net.SessionAuth
  alias Aesir.Net.TimeSync
  alias Aesir.Net.TimeSyncAck
  alias Aesir.ZoneServer.CharacterLoader
  alias Aesir.ZoneServer.Map.Owner
  alias Aesir.ZoneServer.Network.MessageRouter
  alias Aesir.ZoneServer.Unit.Player.PlayerSession
  alias Aesir.ZoneServer.Unit.Player.PlayerSupervisor

  @protocol_version 1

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
          char_id: char_id
        } = auth,
        :control,
        session_data
      ) do
    with {:ok, _session} <- SessionManager.validate_session(account_id, login_id1, login_id2),
         {:ok, entry} <- verify_zone_token(account_id, char_id, auth.zone_auth_token),
         {:ok, player_pid, {x, y}} <- enter(entry, account_id, char_id) do
      Logger.debug("Started PlayerSession #{inspect(player_pid)} for char #{char_id}")

      enter_ack = %EnterAck{
        account_id: account_id,
        x: x,
        y: y,
        dir: 0,
        start_time: System.system_time(:millisecond),
        font: 0
      }

      final_session =
        session_data |> build_session_data(auth) |> Map.put(:player_session_pid, player_pid)

      Metrics.entry(:zone_auth, :success)
      {:ok, final_session, [{:enter_ack, enter_ack}]}
    else
      {:error, :session_not_found} = error ->
        Metrics.entry(:zone_auth, :rejected)
        Logger.warning("Session not found for account #{account_id}")
        error

      {:error, :invalid_credentials} = error ->
        Metrics.entry(:zone_auth, :rejected)
        Logger.warning("Session credentials mismatch for account #{account_id}")
        error

      {:error, :invalid_zone_token} = error ->
        Metrics.entry(:zone_auth, :rejected)
        Logger.warning("Invalid zone auth token for account #{account_id} (char #{char_id})")
        error

      {:error, :already_online} = error ->
        Metrics.entry(:zone_auth, :rejected)
        Logger.warning("Character #{char_id} is already online")
        error

      {:error, :character_load_failed} = error ->
        Metrics.entry(:zone_auth, :error)
        Logger.error("Failed to load character #{char_id}")
        error

      {:error, :map_unavailable} = error ->
        Metrics.entry(:zone_auth, :error)
        Logger.warning("Character #{char_id} refused: its map does not run on this node")
        error

      {:error, reason} = error ->
        Metrics.entry(:zone_auth, :error)
        Logger.error("Failed to handle SessionAuth: #{inspect(reason)}")
        error
    end
  end

  def handle_message(%HomunculusRequest{} = request, channel, session_data)
      when channel != :gameplay do
    result = %HomunculusResult{
      request_id: request.request_id,
      success: false,
      error: :HOMUNCULUS_ERROR_WRONG_CHANNEL
    }

    MessageRouter.send_to(self(), result)
    {:ok, session_data}
  end

  def handle_message(%PetRequest{} = request, channel, session_data)
      when channel != :gameplay do
    result = %PetResult{
      request_id: request.request_id,
      success: false,
      error: :PET_ERROR_WRONG_CHANNEL
    }

    MessageRouter.send_to(self(), result)
    {:ok, session_data}
  end

  def handle_message(%TimeSync{}, _channel, session_data) do
    {:ok, session_data, [{:time_sync_ack, %TimeSyncAck{server_tick: ServerTick.now()}}]}
  end

  def handle_message(message, _channel, session_data) do
    forward_to_player_session(message, session_data)
  end

  defp forward_to_player_session(message, session_data) do
    case get_player_session_pid(session_data) do
      {:ok, pid} ->
        PlayerSession.deliver_message(pid, message)
        {:ok, session_data}

      :no_session ->
        Logger.warning(
          "Unhandled #{inspect(message.__struct__)} in ZoneServer (no player session)"
        )

        {:ok, session_data}
    end
  end

  defp enter(:login, account_id, char_id) do
    with :ok <- PlayerSupervisor.take_over(char_id),
         {:ok, character} <- CharacterLoader.load_character(char_id, account_id),
         :ok <- ensure_map_local(character.last_map),
         {:ok, player_pid} <-
           PlayerSupervisor.start_player(%{
             entry: :login,
             character: character,
             connection_pid: self()
           }) do
      {:ok, player_pid, {character.last_x, character.last_y}}
    end
  end

  # Refused before the import confirms, the player stays with the session it left,
  # which saves it. After that, the end of this connection logs it out here.
  defp enter({:handoff, handoff}, _account_id, char_id) do
    with :ok <- ensure_map_local(handoff.map),
         {:ok, player_pid} <-
           PlayerSupervisor.start_player(%{
             handoff: handoff,
             char_id: char_id,
             connection_pid: self()
           }),
         {:ok, {_map, x, y}} <- PlayerSession.await_import(player_pid) do
      {:ok, player_pid, {x, y}}
    end
  end

  defp ensure_map_local(map),
    do: if(Owner.serves?(map), do: :ok, else: {:error, :map_unavailable})

  defp verify_zone_token(account_id, char_id, token) do
    case SessionManager.consume_zone_token(account_id, char_id, token) do
      :ok ->
        {:ok, :login}

      {:handoff, _handoff} = entry ->
        {:ok, entry}

      {:error, reason} ->
        if enforce_zone_token?() or SessionManager.handoff_arrival?(account_id, token) do
          {:error, :invalid_zone_token}
        else
          Logger.warning(
            "Zone auth token #{reason} for account #{account_id} (char #{char_id}); allowing because enforcement is disabled"
          )

          {:ok, :login}
        end
    end
  end

  defp enforce_zone_token?, do: Application.get_env(:zone_server, :enforce_zone_auth_token, true)

  defp build_session_data(session_data, %SessionAuth{} = auth) do
    Map.merge(session_data, %{
      account_id: auth.account_id,
      char_id: auth.char_id,
      login_id1: auth.login_id1,
      login_id2: auth.login_id2,
      sex: auth.sex
    })
  end

  defp get_player_session_pid(session_data) do
    case Map.get(session_data, :player_session_pid) do
      pid when is_pid(pid) -> {:ok, pid}
      _ -> :no_session
    end
  end
end
