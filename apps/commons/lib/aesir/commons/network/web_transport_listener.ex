defmodule Aesir.Commons.Network.WebTransportListener do
  @moduledoc """
  Opt-in WebTransport over HTTP/3 listener for browser clients.

  Browsers cannot open raw QUIC connections, so they reach the same handlers through a
  WebTransport session on a separate UDP port. Each session gets its own
  `Aesir.Commons.Network.QuicConnection` owner, client id and `QuinnetCodec` framing.
  `Aesir.Commons.Network.QuicListener` is unaffected.

  Nothing listens unless the application has a `:webtransport` configuration
  (see `children/2`). A request must name the exact path and carry one allowed `Origin`:
  other paths get 404, other origins 403.

  ## Options

  Takes `:name`, `:port`, `:impl_module`, `:conn_sup`, `:cert_dir`, `:idle_timeout`,
  `:keep_alive_interval` and `:max_datagram_frame_size` as `QuicListener` does, plus:

    * `:path` - required, the exact request path, for example `"/aesir"`
    * `:origins` - required, non-empty list of origins exactly as browsers send them:
      lowercase `scheme://host[:port]`, without a trailing slash or a default port
    * `:ip` - address to bind, default loopback
  """
  alias Aesir.Commons.Network.QuicListener
  alias Aesir.Commons.Network.WebTransportSession

  @origin ~r{\Ahttps?://[^A-Z\s/?#@*,]+\z}
  @path ~r{\A/[^\s?#]*\z}

  @doc """
  Returns the listener's child spec if `app` has a `:webtransport` configuration, else `[]`.
  """
  @spec children(atom(), keyword()) :: [:supervisor.child_spec()]
  def children(app, opts) do
    case Application.fetch_env(app, :webtransport) do
      {:ok, config} -> [child_spec(Keyword.merge(config, opts))]
      :error -> []
    end
  end

  @spec child_spec(keyword()) :: :supervisor.child_spec()
  def child_spec(opts) do
    path = validate_path!(Keyword.fetch!(opts, :path))

    session_opts = %{
      origins: validate_origins!(Keyword.fetch!(opts, :origins)),
      impl_module: Keyword.fetch!(opts, :impl_module),
      conn_sup: Keyword.fetch!(opts, :conn_sup)
    }

    settings = :webtransport.h3_settings()

    h3_opts = Map.drop(settings, [:connection_handler, :quic_opts])

    quic_opts =
      settings.quic_opts
      |> Map.merge(QuicListener.transport_opts(opts))
      |> Map.merge(%{
        alpn: ["h3"],
        extra_socket_opts: [ip: Keyword.get(opts, :ip, {127, 0, 0, 1})],
        stream_reset_final_size: true,
        notify_streams_available: true,
        # The router registry belongs to the process that creates it, so routers start
        # here, in the listener, and not in the connection that runs `alpn_handler`.
        connection_handler: fn conn -> {:ok, settings.connection_handler.(conn).owner} end,
        alpn_handler: fn conn, "h3", router ->
          handler = fn h3, stream, _method, requested, headers ->
            if requested == path,
              do: accept(h3, stream, headers, router, session_opts),
              else: refuse(h3, stream, 404)
          end

          :quic_h3.accept(conn, Map.merge(h3_opts, %{owner: router, handler: handler}))
        end
      })

    :quic.server_spec(Keyword.fetch!(opts, :name), Keyword.fetch!(opts, :port), quic_opts)
  end

  defp accept(h3, stream, headers, router, session_opts) do
    accept_opts = %{transport: :h3, handler: WebTransportSession, handler_opts: session_opts}

    case :webtransport.accept(h3, stream, headers, accept_opts) do
      {:ok, session} ->
        attach_router(router, h3, stream)
        WebTransportSession.established(session)

      {:error, :not_connect_method} ->
        refuse(h3, stream, 405)

      {:error, _already_answered} ->
        :ok
    end
  end

  # NOTE: webtransport 0.5.17 routers learn their HTTP/3 connection from the first client
  # stream or datagram and refuse to open streams before it, but our client waits for the
  # server's client-id stream. An empty datagram, which QuicConnection ignores, teaches it.
  # Remove once webtransport passes the connection to server routers itself.
  defp attach_router(router, h3, stream) do
    send(router, {:quic_h3, h3, {:datagram, stream, ""}})
    ^h3 = :webtransport_h3_router.get_h3_conn(router)
    :ok
  end

  defp refuse(h3, stream, status), do: :quic_h3.respond(h3, stream, status, [], "")

  defp validate_path!(path) do
    if is_binary(path) and path =~ @path,
      do: path,
      else: raise(ArgumentError, "invalid WebTransport path: #{inspect(path)}")
  end

  defp validate_origins!([_ | _] = origins) do
    case Enum.reject(origins, &(is_binary(&1) and &1 =~ @origin)) do
      [] -> origins
      invalid -> raise ArgumentError, "invalid WebTransport origins: #{inspect(invalid)}"
    end
  end

  defp validate_origins!(_origins),
    do: raise(ArgumentError, "WebTransport needs at least one allowed origin")
end
