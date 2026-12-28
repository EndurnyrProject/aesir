defmodule Aesir.Commons.Network.QuicListenerTest do
  use ExUnit.Case, async: false

  alias Aesir.Commons.Network.QuicListener

  @moduletag :tmp_dir
  @name "game.example.com"

  setup %{tmp_dir: dir} do
    old = Application.fetch_env!(:commons, :quic_credentials)
    on_exit(fn -> Application.put_env(:commons, :quic_credentials, old) end)
    cert = Path.join(dir, "fullchain.pem")
    key = Path.join(dir, "key.pem")
    Application.put_env(:commons, :quic_credentials, {cert, key})
    %{cert: cert, key: key}
  end

  test "a client trusting only the root authenticates the listener through its intermediate",
       ctx do
    {leaf, root} = write_chain(ctx)
    authenticate(leaf, root)
  end

  test "accepts a matching RSA key in PKCS#8 format", ctx do
    {leaf, root} = write_chain(ctx, {:rsa, 2048, 65_537})
    [entry] = :public_key.pem_decode(File.read!(ctx.key))
    key = :public_key.pem_entry_decode(entry)

    File.write!(
      ctx.key,
      :public_key.pem_encode([:public_key.pem_entry_encode(:PrivateKeyInfo, key)])
    )

    authenticate(leaf, root)
  end

  test "missing or partial production configuration never falls back to development", ctx do
    for paths <- [{nil, nil}, {ctx.cert, nil}, {nil, ctx.key}] do
      Application.put_env(:commons, :quic_credentials, paths)
      assert_raise ArgumentError, fn -> listener(self()) end
    end
  end

  test "refuses unreadable files, malformed PEM and invalid intermediate certificates", ctx do
    assert_raise File.Error, fn -> listener(self()) end
    write_chain(ctx)
    File.write!(ctx.key, "not a key")
    assert_raise ArgumentError, ~r/AESIR_QUIC_KEY_FILE/, fn -> listener(self()) end
    write_chain(ctx)

    File.write!(ctx.cert, :public_key.pem_encode([{:Certificate, "invalid", :not_encrypted}]), [
      :append
    ])

    assert_raise ArgumentError, ~r/AESIR_QUIC_CERT_FILE/, fn -> listener(self()) end
  end

  test "rejects a key from a different certificate before opening the socket", ctx do
    write_chain(ctx)
    other = :public_key.generate_key({:namedCurve, :secp256r1})

    File.write!(
      ctx.key,
      :public_key.pem_encode([:public_key.pem_entry_encode(:PrivateKeyInfo, other)])
    )

    assert_raise ArgumentError, fn -> listener(self()) end
  end

  defp authenticate(leaf, root) do
    sup = start_supervised!({DynamicSupervisor, strategy: :one_for_one})
    server = start_supervised!(listener(sup))
    [socket | _] = :quic_listener_sup.get_listeners(server)
    port = :quic_listener.get_port(socket)
    opts = %{verify: true, server_name: @name, cacerts: [root], alpn: []}
    {:ok, conn} = :quic.connect({127, 0, 0, 1}, port, opts, self())
    assert_receive {:quic, ^conn, {:connected, _}}, 3_000
    assert {:ok, ^leaf} = :quic.peercert(conn)
    assert_receive {:quic, ^conn, {:stream_data, _, _, _}}, 3_000
    :quic.close(conn, :normal)
  end

  defp listener(sup) do
    QuicListener.child_spec(name: __MODULE__, port: 0, conn_sup: sup, impl_module: __MODULE__)
  end

  defp write_chain(ctx, key \\ {:namedCurve, :secp256r1}) do
    san = {:Extension, {2, 5, 29, 17}, false, [dNSName: String.to_charlist(@name)]}
    peer = [key: key, extensions: [san]]
    data = :public_key.pkix_test_data(%{root: [], intermediates: [[]], peer: peer})
    [root, intermediate | _] = data[:cacerts]
    {type, der} = data[:key]
    certs = Enum.map([data[:cert], intermediate], &{:Certificate, &1, :not_encrypted})
    File.write!(ctx.cert, :public_key.pem_encode(certs))
    File.write!(ctx.key, :public_key.pem_encode([{type, der, :not_encrypted}]))
    {data[:cert], root}
  end
end
