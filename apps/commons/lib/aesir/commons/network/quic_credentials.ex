defmodule Aesir.Commons.Network.QuicCredentials do
  @moduledoc """
  Loads the server identity before a QUIC listener binds its socket.
  """

  @min_rsa_modulus 2 ** 2047
  @secp256r1 {1, 2, 840, 10_045, 3, 1, 7}
  @secp384r1 {1, 3, 132, 0, 34}

  @doc "Returns the leaf, intermediates in wire order and signing key."
  @spec load!(keyword()) :: {binary(), [binary()], :public_key.private_key()}
  def load!(opts) do
    case Application.fetch_env!(:commons, :quic_credentials) do
      :development -> development_credentials(opts)
      {cert, key} when is_binary(cert) and is_binary(key) -> load_pem!(cert, key)
      _ -> raise ArgumentError, "set both AESIR_QUIC_CERT_FILE and AESIR_QUIC_KEY_FILE"
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp development_credentials(opts) do
    dir = Keyword.get(opts, :cert_dir, Application.app_dir(:commons, "priv/quic_cert"))
    cert = File.read!(Path.join(dir, "cert.der"))
    key = :public_key.der_decode(:ECPrivateKey, File.read!(Path.join(dir, "key.der")))
    {cert, [], key}
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp load_pem!(cert_path, key_path) do
    with {:ok, leaf, chain, public_key} <- decode_chain(File.read!(cert_path)),
         {:ok, key} <- matching_key(File.read!(key_path), public_key) do
      {leaf, chain, key}
    else
      :invalid_chain ->
        raise ArgumentError, "invalid AESIR_QUIC_CERT_FILE: expected a valid leaf-first PEM chain"

      :invalid_key ->
        raise ArgumentError,
              "invalid AESIR_QUIC_KEY_FILE: expected a matching unencrypted PEM key"
    end
  end

  defp decode_chain(pem) do
    entries = :public_key.pem_decode(pem)
    [leaf | chain] = certs = Enum.map(entries, fn {:Certificate, der, :not_encrypted} -> der end)
    # Check the supplied path, not client trust. The root normally isn't in fullchain.pem.
    [top | path] = Enum.reverse(certs)
    {:ok, {public_key, _}} = :public_key.pkix_path_validation(top, path, [])
    {:ok, leaf, chain, verification_key(public_key)}
  rescue
    _ -> :invalid_chain
  end

  defp verification_key({_, {:RSAPublicKey, modulus, _} = key, _})
       when modulus >= @min_rsa_modulus, do: key

  defp verification_key({_, {:ECPoint, _} = point, {:namedCurve, oid} = curve})
       when oid in [@secp256r1, @secp384r1], do: {point, curve}

  defp matching_key(pem, public_key) do
    [{type, _, :not_encrypted} = entry] = :public_key.pem_decode(pem)
    true = type in [:PrivateKeyInfo, :ECPrivateKey, :RSAPrivateKey]
    key = :public_key.pem_entry_decode(entry)
    challenge = :crypto.strong_rand_bytes(32)
    signature = :public_key.sign(challenge, :sha256, key)
    true = :public_key.verify(challenge, :sha256, signature, public_key)
    {:ok, key}
  rescue
    # Decoder errors and failed matches can contain the private key.
    _ -> :invalid_key
  end
end
