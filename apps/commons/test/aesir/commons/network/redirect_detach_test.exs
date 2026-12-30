defmodule Aesir.Commons.Network.RedirectDetachTest do
  use ExUnit.Case, async: true

  alias Aesir.Commons.Network.QuicConnection
  alias Aesir.Commons.Network.QuinnetCodec
  alias Aesir.Net.Envelope
  alias Aesir.Net.MapLoaded
  alias Aesir.Net.SessionAuth
  alias Aesir.Net.ZoneServerInfo

  @receive_timeout 1_000

  defmodule FakeTransport do
    @moduledoc false

    def open_unidirectional_stream(_conn), do: {:ok, 200}

    def send_data(conn, _sid, frame, _fin) do
      {:monitors, monitors} = Process.info(self(), :monitors)
      send(conn, {:sent, self(), frame, monitors})
      :ok
    end

    def close(conn, :normal) do
      send(conn, {:closed, self()})
      :ok
    end
  end

  defmodule Handler do
    @moduledoc false
    @behaviour QuicConnection

    @impl true
    def handle_message(%SessionAuth{}, :control, %{test: test} = data) do
      send(test, {:auth_attempt, self()})
      {:ok, data}
    end

    def handle_message(%MapLoaded{}, channel, %{test: test} = data) do
      send(test, {:forwarded, self(), channel, Map.get(data, :player_session_pid)})
      {:ok, data}
    end
  end

  test "sends the redirect before detaching, ignoring further input and the old session's DOWN" do
    {old_owner, old_session} = start_connection()
    {new_owner, new_session} = start_connection(:new_connection)
    old_owner_ref = Process.monitor(old_owner)
    old_session_ref = :sys.get_state(old_owner).session_monitor_ref

    assert is_reference(old_session_ref)

    redirect = %ZoneServerInfo{char_id: 1, map_name: "geffen", ip: "127.0.0.1", port: 5133}
    send(old_owner, {:send, :control, {:zone_server_info, redirect}})
    send(old_owner, :session_moved)

    assert_receive {:sent, ^old_owner, frame, monitors}, @receive_timeout
    assert {:process, old_session} in monitors
    assert {:ok, 0, payload, ""} = QuinnetCodec.decode_reliable(frame)
    assert {:ok, %Envelope{body: {:zone_server_info, ^redirect}}} = Envelope.decode(payload)

    assert %{session_data: remaining, session_monitor_ref: nil} = :sys.get_state(old_owner)
    refute Map.has_key?(remaining, :player_session_pid)
    assert {:monitors, monitors} = Process.info(old_owner, :monitors)
    refute {:process, old_session} in monitors

    send(old_owner, {:DOWN, old_session_ref, :process, old_session, :normal})
    send_frame(old_owner, :control, :session_auth, %SessionAuth{})
    send_frame(old_owner, :gameplay, :map_loaded, %MapLoaded{})

    datagram =
      QuinnetCodec.encode_datagram(
        QuinnetCodec.channel_id(:snapshots),
        envelope(:map_loaded, %MapLoaded{})
      )

    send(old_owner, {:quic, self(), {:datagram, datagram}})
    :sys.get_state(old_owner)

    refute_received {:auth_attempt, ^old_owner}
    refute_received {:forwarded, ^old_owner, _, _}

    send(old_owner, {:quic, self(), {:closed, :peer_closed}})
    assert_receive {:closed, ^old_owner}, @receive_timeout
    assert_receive {:DOWN, ^old_owner_ref, :process, ^old_owner, :normal}, @receive_timeout

    send_frame(new_owner, :gameplay, :map_loaded, %MapLoaded{})
    assert_receive {:forwarded, ^new_owner, :gameplay, ^new_session}, @receive_timeout
    assert Process.alive?(new_session)
  end

  test "force closes a detached connection after five seconds if the client stays open" do
    {owner, session} = start_connection()
    owner_ref = Process.monitor(owner)
    started_at = System.monotonic_time(:millisecond)
    send(owner, :session_moved)

    assert_receive {:closed, ^owner}, 5_000 + @receive_timeout
    assert System.monotonic_time(:millisecond) - started_at >= 5_000
    assert_receive {:DOWN, ^owner_ref, :process, ^owner, :normal}, @receive_timeout
    assert Process.alive?(session)
  end

  defp start_connection(id \\ :old_connection) do
    session = start_supervised!({Agent, fn -> nil end}, id: {id, :session})

    owner =
      start_supervised!(
        {QuicConnection,
         conn: self(),
         transport: FakeTransport,
         impl_module: Handler,
         session_data: %{test: self(), player_session_pid: session}},
        id: id
      )

    send_frame(owner, :control, :session_auth, %SessionAuth{})
    assert_receive {:auth_attempt, ^owner}, @receive_timeout
    {owner, session}
  end

  defp send_frame(owner, channel, tag, message) do
    frame = QuinnetCodec.encode_reliable(QuinnetCodec.channel_id(channel), envelope(tag, message))
    send(owner, {:quic, self(), {:stream_data, 0, frame, false}})
  end

  defp envelope(tag, message) do
    {:ok, iodata, _size} = Envelope.encode(%Envelope{body: {tag, message}})
    IO.iodata_to_binary(iodata)
  end
end
