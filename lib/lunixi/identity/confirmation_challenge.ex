defmodule Lunixi.Identity.ConfirmationChallenge do
  @moduledoc false
  # The derived challenge of a reservation confirmation, checked on your side
  # (the Node SDK's confirmation-challenge.js):
  #
  #   contextDigest = lowercase hex of SHA-256 over the UTF-8 canonical JSON
  #                   of context (the canonical JSON of the arguments digest;
  #                   the context holds only strings, null and the integer v)
  #   challenge     = base64url (no padding) of SHA-256(serverNonce bytes (32)
  #                   ‖ contextDigest bytes (32))

  alias Lunixi.Error
  alias Lunixi.Identity.ArgumentsDigest

  @context_type "agent_confirmation_context"
  @context_version 1
  @nonce_bytes 32
  @base64url_43 ~r/\A[A-Za-z0-9_-]{43}\z/
  @lower_hex_64 ~r/\A[0-9a-f]{64}\z/

  @doc false
  def context_digest(context) when is_map(context) and not is_struct(context) do
    with {:ok, canonical} <- ArgumentsDigest.canonical(context) do
      {:ok, Base.encode16(:crypto.hash(:sha256, canonical), case: :lower)}
    end
  end

  def context_digest(_context),
    do:
      {:error, %Error{kind: :invalid, code: "IDENTITY_CONFIRMATION_CONTEXT", fields: ["context"]}}

  @doc false
  def derive(server_nonce, context_digest) do
    cond do
      nonce(server_nonce) == :error ->
        {:error, %Error{kind: :invalid, code: "IDENTITY_VALUE", fields: ["serverNonce"]}}

      not (is_binary(context_digest) and Regex.match?(@lower_hex_64, context_digest)) ->
        {:error, %Error{kind: :invalid, code: "IDENTITY_VALUE", fields: ["contextDigest"]}}

      true ->
        {:ok, nonce} = nonce(server_nonce)
        {:ok, challenge_of(nonce, context_digest)}
    end
  end

  @doc false
  def verify(%{} = answer) when not is_struct(answer) do
    with {:ok, nonce} <- nonce(member(answer, "serverNonce")),
         context when is_map(context) and not is_struct(context) <- member(answer, "context"),
         true <- verifiable?(context),
         challenge when is_binary(challenge) <- member(answer, "challenge"),
         true <- Regex.match?(@base64url_43, challenge),
         {:ok, given} <- given_digest(answer),
         {:ok, digest} <- context_digest(context) do
      digest_matches = is_nil(given) or equal?(digest, given)
      challenge_matches = equal?(challenge_of(nonce, digest), challenge)
      digest_matches and challenge_matches
    else
      _ -> false
    end
  end

  def verify(_answer), do: false

  # `typ` and `v` known, every other member a string or nil.
  defp verifiable?(context) do
    member(context, "typ") == @context_type and member(context, "v") == @context_version and
      Enum.all?(context, fn {key, value} ->
        to_string(key) == "v" or is_nil(value) or is_binary(value)
      end)
  end

  # contextDigest is optional; when present it must be 64 lowercase hex.
  defp given_digest(answer) do
    if has_member?(answer, "contextDigest") do
      case member(answer, "contextDigest") do
        digest when is_binary(digest) ->
          if Regex.match?(@lower_hex_64, digest), do: {:ok, digest}, else: :error

        _ ->
          :error
      end
    else
      {:ok, nil}
    end
  end

  defp member(map, key), do: Map.get(map, key, Map.get(map, String.to_atom(key)))

  defp has_member?(map, key), do: Map.has_key?(map, key) or Map.has_key?(map, String.to_atom(key))

  # Strict unpadded base64url of exactly 32 bytes.
  defp nonce(value) when is_binary(value) do
    with true <- Regex.match?(@base64url_43, value),
         {:ok, decoded} when byte_size(decoded) == @nonce_bytes <-
           Base.url_decode64(value, padding: false),
         true <- Base.url_encode64(decoded, padding: false) == value do
      {:ok, decoded}
    else
      _ -> :error
    end
  end

  defp nonce(_value), do: :error

  defp challenge_of(nonce, context_digest) do
    digest = Base.decode16!(context_digest, case: :lower)
    Base.url_encode64(:crypto.hash(:sha256, nonce <> digest), padding: false)
  end

  # Constant time: both sides are hashed to the same length first, and the
  # lengths are compared too.
  defp equal?(left, right) do
    same = :crypto.hash_equals(:crypto.hash(:sha256, left), :crypto.hash(:sha256, right))
    same and byte_size(left) == byte_size(right)
  end
end
