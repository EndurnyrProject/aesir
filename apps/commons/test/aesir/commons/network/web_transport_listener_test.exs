defmodule Aesir.Commons.Network.WebTransportListenerTest do
  use ExUnit.Case, async: false

  alias Aesir.Commons.Network.QuicListener
  alias Aesir.Commons.Network.QuinnetCodec
  alias Aesir.Commons.Network.WebTransportListener
  alias Aesir.Net.Envelope
  alias Aesir.Net.Hello
  alias Aesir.Net.HelloAck

  @origin "https://play.example.com"
  @path "/game"
  @timeout 3_000

  defmodule EchoHandler do
    @moduledoc false
    @behaviour Aesir.Commons.Network.QuicConnection

    @impl true
    def handle_message(%Hello{build: "stop"}, _channel, _session_data), do: {:error, :stopped}

    def handle_message(%Hello{protocol_version: version}, _channel, session_data) do
      {:ok, session_data, [{:hello_ack, %HelloAck{protocol_version: version, accepted: true}}]}
    end
  end

  setup do
    start_supervised!({DynamicSupervisor, name: __MODULE__.ConnSup, strategy: :one_for_one})
    :ok
  end

  for mode <- [:latest, :draft07, :legacy_browser_compat] do
    test "a #{mode} client gets its id, then uses reliable channels and snapshots" do
      {:ok, session} = connect(start_listener(), compat_mode: unquote(mode))

      assert_receive {:webtransport, ^session, {:stream, _, :bidi, <<8::32, id::64>>}}, @timeout
      assert id > 0

      large = 200_000
      {:ok, control} = :webtransport.open_stream(session, :uni)
      :ok = :webtransport.send(session, control, frame(:control, 7, String.duplicate("a", large)))
      assert {:control, 7} = receive_reliable(session)

      :ok = :webtransport.send(session, control, frame(:control, 8, ""))
      assert {:control, 8} = receive_reliable(session)

      datagram = QuinnetCodec.encode_datagram(4, envelope(9, ""))
      :ok = :webtransport.send_datagram(session, datagram)
      assert_receive {:webtransport, ^session, {:datagram, <<4, payload::binary>>}}, @timeout
      assert 9 = ack_version(payload)
    end
  end

  test "each connection has its own id and owner, and closing one leaves the other" do
    port = start_listener()
    {:ok, first} = connect(port)
    {:ok, second} = connect(port)
    assert client_id(first) != client_id(second)

    assert [_, _] = owners = owners()
    refs = Enum.map(owners, &Process.monitor/1)
    :ok = :webtransport.close_session(first)
    assert_receive {:DOWN, ref, :process, _, :normal}, @timeout
    assert ref in refs

    {:ok, stream} = :webtransport.open_stream(second, :uni)
    :ok = :webtransport.send(second, stream, frame(:control, 3, ""))
    assert {:control, 3} = receive_reliable(second)
    assert [_] = owners()
  end

  @tag :capture_log
  test "a handler error closes the client's session" do
    {:ok, session} = connect(start_listener())
    {:ok, stream} = :webtransport.open_stream(session, :uni)
    :ok = :webtransport.send(session, stream, frame(:control, 1, "stop"))
    assert_receive {:webtransport, ^session, :closed}, @timeout
  end

  test "an owner killed without cleanup closes the client's session" do
    {:ok, session} = connect(start_listener())
    client_id(session)
    [owner] = owners()
    Process.exit(owner, :kill)
    assert_receive {:webtransport, ^session, :closed}, @timeout
  end

  @tag :capture_log
  test "a client that stops granting credit is closed instead of losing a reliable message" do
    {:ok, session} = connect(start_listener(), max_data: 1)
    assert_receive {:webtransport, ^session, {:stream, _, :bidi, _}}, @timeout
    [owner] = owners()
    large = {:hello, %Hello{build: String.duplicate("a", 5_000_000)}}

    send(owner, {:send, :world, large})
    refute_receive {:webtransport, ^session, :closed}, 100
    send(owner, {:send, :world, large})
    assert_receive {:webtransport, ^session, :closed}, @timeout
  end

  @tag :capture_log
  test "a client that grants too few streams is closed instead of losing a reliable message" do
    port = start_listener()

    {:ok, no_id} = connect(port, max_streams_bidi: 0)
    assert_receive {:webtransport, ^no_id, :closed}, @timeout

    {:ok, no_reply} = connect(port, max_streams_uni: 0)
    client_id(no_reply)
    {:ok, stream} = :webtransport.open_stream(no_reply, :uni)
    :ok = :webtransport.send(no_reply, stream, frame(:control, 1, ""))
    assert_receive {:webtransport, ^no_reply, :closed}, @timeout
  end

  test "refuses other paths, other origins and requests without an origin" do
    port = start_listener()

    for {status, path, headers} <- [
          {404, "/", [{"origin", @origin}]},
          {404, @path <> "/other", [{"origin", @origin}]},
          {403, @path, [{"origin", "https://evil.example.com"}]},
          {403, @path, [{"origin", @origin <> ".evil.com"}]},
          {403, @path, [{"origin", @origin}, {"origin", "https://evil.example.com"}]},
          {403, @path, []}
        ] do
      assert {:error, {:http_error, ^status}} = connect(port, path: path, headers: headers)
    end

    assert [] = owners()
  end

  test "a client that offers no h3 protocol is refused" do
    port = start_listener()
    {:ok, conn} = :quic.connect({127, 0, 0, 1}, port, %{verify: false, alpn: []}, self())
    assert_receive {:quic, ^conn, {:closed, _}}, @timeout
    assert [] = owners()
  end

  test "refuses to build a listener without an explicit path and exact origins" do
    for bad <- [
          [origins: []],
          [origins: ["*"]],
          [origins: ["null"]],
          [origins: [@origin <> "/"]],
          [origins: ["https://Play.example.com"]],
          [path: ""],
          [path: "game"]
        ] do
      assert_raise ArgumentError, fn -> WebTransportListener.child_spec(opts(bad)) end
    end

    for missing <- [:path, :origins] do
      assert_raise KeyError, fn ->
        WebTransportListener.child_spec(Keyword.delete(opts([]), missing))
      end
    end
  end

  test "starts nothing unless the application is configured" do
    common = Keyword.take(opts([]), [:name, :impl_module, :conn_sup])
    assert [] = WebTransportListener.children(:commons, common)

    on_exit(fn -> Application.delete_env(:commons, :webtransport) end)
    Application.put_env(:commons, :webtransport, port: 0, path: @path, origins: [@origin])
    assert [%{id: __MODULE__}] = WebTransportListener.children(:commons, common)
  end

  test "binds loopback unless told otherwise" do
    start_listener()
    assert {:ok, {{127, 0, 0, 1}, _}} = sockname()
  end

  test "the raw QUIC listener serves the same protocol beside WebTransport" do
    start_listener()

    native =
      start_supervised!(
        QuicListener.child_spec(
          name: :native_beside_webtransport,
          port: 0,
          impl_module: EchoHandler,
          conn_sup: __MODULE__.ConnSup
        )
      )

    [listener] = :quic_listener_sup.get_listeners(native)
    port = :quic_listener.get_port(listener)

    {:ok, conn} =
      :quic.connect(
        {127, 0, 0, 1},
        port,
        %{verify: false, alpn: [], max_datagram_frame_size: 65_535},
        self()
      )

    assert_receive {:quic, ^conn, {:connected, _}}, @timeout
    assert_receive {:quic, ^conn, {:stream_data, _, <<8::32, _::64>>, _}}, @timeout

    {:ok, stream} = :quic.open_unidirectional_stream(conn)
    :ok = :quic.send_data(conn, stream, frame(:gameplay, 5, ""), false)
    assert_receive {:quic, ^conn, {:stream_data, _, reply, _}}, @timeout
    assert {:ok, 1, payload, ""} = QuinnetCodec.decode_reliable(reply)
    assert 5 = ack_version(payload)

    :ok = :quic.send_datagram(conn, QuinnetCodec.encode_datagram(4, envelope(6, "")))
    assert_receive {:quic, ^conn, {:datagram, <<4, payload::binary>>}}, @timeout
    assert 6 = ack_version(payload)
    :quic.close(conn, :normal)
  end

  defp opts(overrides) do
    Keyword.merge(
      [
        name: __MODULE__,
        port: 0,
        path: @path,
        origins: [@origin],
        impl_module: EchoHandler,
        conn_sup: __MODULE__.ConnSup
      ],
      overrides
    )
  end

  defp start_listener do
    start_supervised!(WebTransportListener.child_spec(opts([])))
    {:ok, {_ip, port}} = sockname()
    port
  end

  defp sockname do
    {:ok, server} = fetch_child(__MODULE__)
    [listener] = :quic_listener_sup.get_listeners(server)
    :quic_listener.get_sockname(listener)
  end

  defp fetch_child(id) do
    {:ok, sup} = ExUnit.fetch_test_supervisor()
    {_, pid, _, _} = sup |> Supervisor.which_children() |> List.keyfind(id, 0)
    {:ok, pid}
  end

  defp connect(port, overrides \\ []) do
    {path, overrides} = Keyword.pop(overrides, :path, @path)

    defaults = %{
      transport: :h3,
      verify: :verify_none,
      timeout: @timeout,
      headers: [{"origin", @origin}]
    }

    :webtransport.connect({127, 0, 0, 1}, port, path, Map.merge(defaults, Map.new(overrides)))
  end

  defp client_id(session) do
    assert_receive {:webtransport, ^session, {:stream, _, :bidi, <<8::32, id::64>>}}, @timeout
    id
  end

  defp owners do
    for {_, pid, _, _} <- DynamicSupervisor.which_children(__MODULE__.ConnSup), do: pid
  end

  defp frame(channel, version, build) do
    QuinnetCodec.encode_reliable(QuinnetCodec.channel_id(channel), envelope(version, build))
  end

  defp envelope(version, build) do
    hello = %Hello{protocol_version: version, build: build}
    {:ok, iodata, _size} = Envelope.encode(%Envelope{seq: 1, body: {:hello, hello}})
    IO.iodata_to_binary(iodata)
  end

  defp receive_reliable(session) do
    assert_receive {:webtransport, ^session, {:stream, _, :uni, reply}}, @timeout
    {:ok, channel, payload, ""} = QuinnetCodec.decode_reliable(reply)
    {QuinnetCodec.channel_name(channel), ack_version(payload)}
  end

  defp ack_version(payload) do
    {:ok, %Envelope{body: {:hello_ack, %HelloAck{protocol_version: version}}}} =
      Envelope.decode(payload)

    version
  end
end
