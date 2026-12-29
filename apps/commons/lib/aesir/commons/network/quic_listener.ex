defmodule Aesir.Commons.Network.QuicListener do
  @moduledoc """
  QUIC listener child spec for accepting client connections.

  `child_spec/1` builds an `erlang_quic` server child spec (via `:quic.server_spec/3`)
  whose `connection_handler` starts a `Aesir.Commons.Network.QuicConnection` owner
  under a `DynamicSupervisor` and transfers ownership to it. Embed both the
  connection supervisor and this listener in an application's supervision tree:

      children = [
        {DynamicSupervisor, name: MyApp.QuicConnSup, strategy: :one_for_one},
        {Aesir.Commons.Network.QuicListener,
         name: :my_app_quic,
         port: 6900,
         impl_module: MyApp,
         conn_sup: MyApp.QuicConnSup}
      ]

  ## Options

    * `:name` - required, atom naming the QUIC server
    * `:port` - required, listen port (`0` for an ephemeral port)
    * `:impl_module` - required, module implementing `c:Aesir.Commons.Network.QuicConnection.handle_message/3`
    * `:conn_sup` - required, the `DynamicSupervisor` connections are started under
    * `:alpn` - list of accepted ALPN protocol ids, default `[]`. An empty list disables
      the ALPN check, which `quic` 2.6+ enforces strictly (RFC 9001); the Lifthrasir client
      (bevy_quinnet 0.22) offers no ALPN, so a non-empty list rejects it with TLS alert 120
    * `:cert_dir` - development only: override the directory holding `cert.der`/`key.der`
    * `:max_datagram_frame_size` - default `65_535`
    * `:idle_timeout` - max idle timeout in ms before the connection is closed, default `30_000`
    * `:keep_alive_interval` - PING interval keeping quiet connections alive: `:auto` (half the
      idle timeout, min 5s), an explicit ms value (min `5_000`), or `:disabled`. Default `:auto`
  """
  alias Aesir.Commons.Network.QuicConnection
  alias Aesir.Commons.Network.QuicCredentials

  @default_alpn []
  @default_max_datagram_frame_size 65_535
  @default_idle_timeout 30_000
  @default_keep_alive_interval :auto

  @spec child_spec(keyword()) :: :supervisor.child_spec()
  def child_spec(opts) do
    name = Keyword.fetch!(opts, :name)
    port = Keyword.fetch!(opts, :port)
    impl_module = Keyword.fetch!(opts, :impl_module)
    conn_sup = Keyword.fetch!(opts, :conn_sup)

    quic_opts =
      Map.merge(transport_opts(opts), %{
        alpn: Keyword.get(opts, :alpn, @default_alpn),
        connection_handler: connection_handler(conn_sup, impl_module)
      })

    :quic.server_spec(name, port, quic_opts)
  end

  @doc """
  Builds the identity, datagram and liveness options every QUIC-based listener uses.
  """
  @spec transport_opts(keyword()) :: map()
  def transport_opts(opts) do
    {cert, chain, key} = QuicCredentials.load!(opts)

    %{
      cert: cert,
      cert_chain: chain,
      key: key,
      max_datagram_frame_size:
        Keyword.get(opts, :max_datagram_frame_size, @default_max_datagram_frame_size),
      idle_timeout: Keyword.get(opts, :idle_timeout, @default_idle_timeout),
      keep_alive_interval: Keyword.get(opts, :keep_alive_interval, @default_keep_alive_interval)
    }
  end

  @spec connection_handler(Supervisor.supervisor(), module()) :: (pid() ->
                                                                    {:ok, pid()}
                                                                    | {:error, term()})
  defp connection_handler(conn_sup, impl_module) do
    fn conn ->
      case DynamicSupervisor.start_child(
             conn_sup,
             {QuicConnection, conn: conn, impl_module: impl_module}
           ) do
        {:ok, pid} -> {:ok, pid}
        {:ok, pid, _info} -> {:ok, pid}
        {:error, _} = error -> error
      end
    end
  end
end
