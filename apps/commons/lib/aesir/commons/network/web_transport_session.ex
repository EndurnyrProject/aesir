defmodule Aesir.Commons.Network.WebTransportSession do
  @moduledoc """
  Presents a WebTransport session to `Aesir.Commons.Network.QuicConnection` as a connection.

  The `:webtransport_handler` callbacks run in the session process and forward its events to
  the owner as the `{:quic, conn, event}` messages it already handles. The remaining functions
  are the owner's `:transport`, called from the owner process. The session must never call the
  owner synchronously, because the owner calls the session to send.
  """
  @behaviour :webtransport_handler

  alias Aesir.Commons.Network.QuicConnection

  require Logger

  @doc """
  Tells the session that the client has been accepted.

  The owner opens the client-id stream only after this: streams cannot be opened until the
  session is registered with its HTTP/3 connection, which happens after `init/3`.
  """
  @spec established(pid()) :: :ok
  def established(session) do
    send(session, :established)
    :ok
  end

  @impl :webtransport_handler
  def origin_check(headers, %{origins: origins}) do
    with [origin] <- for({"origin", origin} <- headers, do: origin),
         true <- origin in origins do
      :accept
    else
      _ -> {:reject, 403, "origin not allowed"}
    end
  end

  @impl :webtransport_handler
  def init(session, _request, %{conn_sup: conn_sup, impl_module: impl_module}) do
    child = {QuicConnection, conn: session, impl_module: impl_module, transport: __MODULE__}

    with {:ok, owner} <- DynamicSupervisor.start_child(conn_sup, child) do
      Process.monitor(owner)
      {:ok, owner}
    end
  end

  @impl :webtransport_handler
  def handle_stream(stream, _type, data, owner),
    do: forward({:stream_data, stream, data, false}, owner)

  @impl :webtransport_handler
  def handle_datagram(data, owner), do: forward({:datagram, data}, owner)

  @impl :webtransport_handler
  def handle_stream_closed(_stream, _reason, owner), do: {:ok, owner}

  @impl :webtransport_handler
  def handle_info(:established, owner), do: forward({:connected, %{}}, owner)

  def handle_info({:DOWN, _ref, :process, owner, _reason}, owner), do: {:stop, :normal, owner}

  def handle_info(_message, owner), do: {:ok, owner}

  @impl :webtransport_handler
  def terminate(_reason, _owner), do: :ok

  @spec open_stream(pid()) :: {:ok, non_neg_integer()} | {:error, term()}
  def open_stream(session),
    do: reliable(session, fn -> :webtransport.open_stream(session, :bidi) end)

  @spec open_unidirectional_stream(pid()) :: {:ok, non_neg_integer()} | {:error, term()}
  def open_unidirectional_stream(session),
    do: reliable(session, fn -> :webtransport.open_stream(session, :uni) end)

  @spec send_data(pid(), non_neg_integer(), iodata(), boolean()) :: :ok | {:error, term()}
  def send_data(session, stream, data, fin) do
    fin = if fin, do: :fin, else: :nofin

    reliable(session, fn -> :webtransport.send(session, stream, data, fin) end)
  end

  @spec send_datagram(pid(), iodata()) :: :ok | {:error, term()}
  def send_datagram(session, data),
    do: call(fn -> :webtransport.send_datagram(session, data) end)

  @spec close(pid(), term()) :: :ok
  def close(session, _reason), do: :webtransport.close_session(session)

  # A refused open or write would leave a gap in a reliable channel, so it closes the session.
  defp reliable(session, fun) do
    case call(fun) do
      {:error, reason} = error when reason != :closed ->
        Logger.warning("WebTransport session closed, stream refused: #{inspect(reason)}")
        close(session, reason)
        error

      result ->
        result
    end
  end

  defp forward(event, owner) do
    send(owner, {:quic, self(), event})
    {:ok, owner}
  end

  # The session can end while the owner still has messages to send, as `:quic` calls allow.
  defp call(fun) do
    fun.()
  catch
    :exit, {reason, _call} when reason in [:noproc, :normal, :shutdown] -> {:error, :closed}
    :exit, {{:shutdown, _}, _call} -> {:error, :closed}
  end
end
