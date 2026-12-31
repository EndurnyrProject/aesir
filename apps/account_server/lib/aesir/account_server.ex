defmodule Aesir.AccountServer do
  @moduledoc """
  QUIC connection handler for the Account (login) server.

  Implements the `Aesir.Commons.Network.QuicConnection` behaviour: handles the
  Control-channel handshake (`Hello`/`HelloAck`) and the protobuf login flow
  (`LoginRequest` -> `LoginResponse`/`LoginFailed`), reusing the existing auth
  and distributed-session machinery.
  """
  @behaviour Aesir.Commons.Network.QuicConnection

  require Logger

  alias Aesir.Commons.Auth
  alias Aesir.Commons.GameMode, as: CommonsGameMode
  alias Aesir.Commons.InterServer.PubSub
  alias Aesir.Commons.Metrics
  alias Aesir.Commons.SessionManager
  alias Aesir.Net.CharServerHero
  alias Aesir.Net.CharServerInfo
  alias Aesir.Net.Hello
  alias Aesir.Net.HelloAck
  alias Aesir.Net.LoginFailed
  alias Aesir.Net.LoginRequest
  alias Aesir.Net.LoginResponse

  @protocol_version 1

  # Close the connection after this many failed login attempts so a single
  # connection can't be used to brute-force credentials / credential-stuff.
  @max_login_failures 5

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
        %LoginRequest{username: username, password: password},
        :control,
        session_data
      ) do
    Logger.debug("Login attempt for user: #{username}")

    case Auth.authenticate_user(username, password) do
      {:ok, account} -> handle_successful_login(account, session_data)
      {:error, reason} -> handle_auth_failure(reason, session_data)
    end
  end

  def handle_message(message, channel, session_data) do
    Logger.warning("Unhandled #{inspect(message.__struct__)} on #{channel} channel")
    {:ok, session_data}
  end

  # With no char server online the login fails before anything else. An account
  # already on a char or zone server is kicked and this login refused (code 8);
  # the player logs in on a retry once the old session has ended. A login is also
  # refused, without a kick, while a server that may hold the account does not
  # answer. An account that only authenticated here has its old session replaced
  # by this login.
  defp handle_successful_login(account, session_data) do
    with {:ok, char_servers} <- available_char_servers(),
         :ok <- refuse_if_online(account) do
      proceed_with_login(account, with_details(char_servers, account.id), session_data)
    else
      {:error, reason} -> handle_failed_login(reason, session_data)
    end
  end

  defp refuse_if_online(account) do
    case SessionManager.get_online_user(account.id) do
      {:ok, %{server_type: server_type}} when server_type != :account_server ->
        Logger.warning(
          "Duplicate login for account #{account.id} (#{account.userid}). Kicking old session and refusing."
        )

        PubSub.broadcast_kick_connection(account.id, :duplicate_login)
        {:error, :already_online}

      {:error, :unconfirmed} = error ->
        error

      _authed_here_or_offline ->
        :ok
    end
  end

  defp proceed_with_login(account, char_servers, session_data) do
    auth_code = secure_token()
    login_id1 = secure_token()
    login_id2 = secure_token()

    updated_session =
      Map.merge(session_data, %{
        account_id: account.id,
        username: account.userid,
        auth_code: auth_code,
        login_id1: login_id1,
        login_id2: login_id2,
        authenticated: true
      })

    session_for_cluster = %{
      login_id1: login_id1,
      login_id2: login_id2,
      auth_code: auth_code,
      username: account.userid
    }

    case SessionManager.create_session(account.id, session_for_cluster) do
      :ok ->
        SessionManager.set_user_online(account.id, :account_server)

        response = %LoginResponse{
          account_id: account.id,
          login_id1: login_id1,
          login_id2: login_id2,
          sex: sex_code(account.sex),
          auth_token: auth_token(),
          char_servers: char_servers,
          server_time: System.os_time(:second)
        }

        Logger.info("Login successful for account: #{account.userid} (ID: #{account.id})")
        Metrics.entry(:login, :success)
        {:ok, updated_session, [{:login_response, response}]}

      {:error, reason} ->
        Logger.error(
          "Failed to create cluster session for account #{account.id}: #{inspect(reason)}"
        )

        handle_failed_login(reason, session_data)
    end
  end

  defp handle_failed_login(reason, session_data) do
    Metrics.entry(:login, if(reason == :already_online, do: :rejected, else: :error))
    Logger.info("Login failed: #{inspect(reason)}")
    response = %LoginFailed{reason_code: reason_code(reason), message: to_string(reason)}
    {:ok, session_data, [{:login_failed, response}]}
  end

  defp handle_auth_failure(reason, session_data) do
    Metrics.entry(:login, :rejected)
    failures = Map.get(session_data, :login_failures, 0) + 1

    if failures >= @max_login_failures do
      Logger.warning("Closing connection after #{failures} failed login attempts")
      {:error, :too_many_login_failures}
    else
      Logger.info("Login failed (attempt #{failures}): #{inspect(reason)}")
      response = %LoginFailed{reason_code: reason_code(reason), message: to_string(reason)}
      {:ok, Map.put(session_data, :login_failures, failures), [{:login_failed, response}]}
    end
  end

  defp reason_code(:invalid_credentials), do: 1
  defp reason_code(:banned), do: 6
  defp reason_code(:already_online), do: 8
  defp reason_code(:account_not_found), do: 0
  defp reason_code(_), do: 3

  defp sex_code("M"), do: 0
  defp sex_code("F"), do: 1

  defp auth_token do
    :crypto.strong_rand_bytes(16)
    |> Base.encode16(case: :lower)
    |> String.slice(0, 16)
  end

  @spec secure_token() :: non_neg_integer()
  defp secure_token do
    <<value::32>> = :crypto.strong_rand_bytes(4)
    value
  end

  defp available_char_servers do
    case SessionManager.get_servers(:char_server) do
      [] ->
        {:error, :no_char_servers}

      servers ->
        servers
        |> Enum.filter(&(&1.status == :online))
        |> Enum.group_by(& &1.metadata[:cluster_id])
        |> Enum.map(fn {cluster_id, cluster_servers} ->
          best_server = Enum.min_by(cluster_servers, & &1.player_count)

          info = %CharServerInfo{
            name: best_server.metadata[:name],
            ip: ip_to_string(best_server.ip),
            port: best_server.port,
            user_count: best_server.player_count,
            server_type: Map.get(best_server.metadata, :type, 0),
            is_new: Map.get(best_server.metadata, :new, false),
            max_users: Map.get(best_server, :max_players) || 0,
            region: Map.get(best_server.metadata, :region, ""),
            description: Map.get(best_server.metadata, :description, "")
          }

          {cluster_id, info}
        end)
        |> case do
          [] -> {:error, :no_char_servers}
          char_servers -> {:ok, char_servers}
        end
    end
  end

  # Fills what only a granted login needs: the account's heroes and each cluster's
  # rates. Characters are stored account-wide, so every char server lists the same
  # heroes.
  defp with_details(char_servers, account_id) do
    heroes = heroes(account_id)
    rates = cluster_rates()

    Enum.map(char_servers, fn {cluster_id, info} ->
      cluster = Map.get(rates, cluster_id, %{})

      %{
        info
        | heroes: heroes,
          base_exp_rate: Map.get(cluster, :base_exp, 0),
          job_exp_rate: Map.get(cluster, :job_exp, 0),
          drop_rate: Map.get(cluster, :drop, 0)
      }
    end)
  end

  defp heroes(account_id) do
    account_id
    |> Auth.list_character_summaries()
    |> Enum.map(fn summary ->
      %CharServerHero{
        name: summary.name,
        job: summary.class,
        base_level: summary.base_level,
        last_login: unix_seconds(summary.last_login)
      }
    end)
  end

  # Rates are zone-server config, published in each zone's registry metadata.
  defp cluster_rates do
    :zone_server
    |> SessionManager.get_servers()
    |> Enum.filter(&(&1.status == :online))
    |> Map.new(&{&1.metadata[:cluster_id], Map.get(&1.metadata, :rates, %{})})
  end

  defp unix_seconds(nil), do: 0

  defp unix_seconds(%NaiveDateTime{} = at),
    do: at |> DateTime.from_naive!("Etc/UTC") |> DateTime.to_unix()

  defp ip_to_string(ip) when is_tuple(ip), do: ip |> :inet.ntoa() |> List.to_string()
  defp ip_to_string(ip) when is_binary(ip), do: ip
end
