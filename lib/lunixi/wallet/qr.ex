defmodule Lunixi.Wallet.Qr do
  @moduledoc "Wallet QR codes (`/api/v1/wallet/qr`)."
  alias Lunixi.{Error, Routes, Wallet}
  alias Lunixi.Wallet.Values

  @doc """
  Creates a QR code: `qrType`, `currency` and optional `targetEndUserId`,
  `targetExternalCustomerId`, `programId`, `amount`, `expiresInSeconds`,
  `metadata`, `basketItems`, `orderDescription`. Static codes carry no amount;
  dynamic ones require it. A `MERCHANT_DYNAMIC` code requires `basketItems`;
  the other types refuse a basket. The key is required.
  """
  @spec create(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def create(client, request, key),
    do: Wallet.invoke(client, "createQr", body: request, idempotency_key: key)

  @doc "QR codes. Filters: `programId`, `qrType`, `status`, `targetEndUserId`, `limit`, `cursor`."
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}), do: Wallet.page(client, "listQr", query: filters)

  @doc "Every QR code of `list/2` (a lazy `Stream`)."
  @spec iterate(Wallet.client(), Wallet.fields()) :: Enumerable.t()
  def iterate(client, filters \\ %{}), do: Wallet.stream(&list(client, &1), filters)

  @doc "One QR code."
  @spec get(Wallet.client(), String.t()) :: Wallet.result()
  def get(client, qr_id), do: Wallet.invoke(client, "getQr", params: %{"qrId" => qr_id})

  @doc """
  The QR as an image: `{:ok, %Lunixi.Response{content_type: ..., bytes: ...}}`.
  Options: `format:` `"svg"` (default) or `"png"` (`QR_FORMAT`), `scale:` an
  integer 1–20 (`QR_SCALE`). Errors stay JSON.
  """
  @spec image(Wallet.client(), String.t(), keyword()) ::
          {:ok, Lunixi.Response.t()} | {:error, Error.t()}
  def image(client, qr_id, opts \\ []) do
    format = Keyword.get(opts, :format)
    scale = Keyword.get(opts, :scale)

    cond do
      not is_nil(format) and format not in Values.qr_image_formats() ->
        Error.invalid("QR_FORMAT")

      not is_nil(scale) and not (is_integer(scale) and scale in 1..20) ->
        Error.invalid("QR_SCALE")

      true ->
        accept = if format == "png", do: "image/png", else: "image/svg+xml"

        client
        |> Routes.call(Wallet.product(), "getQrImage", Values.route("getQrImage"),
          params: %{"qrId" => qr_id},
          query: %{"format" => format, "scale" => scale},
          accept: accept <> ", application/json"
        )
        |> Routes.binary("image/", "QR_CONTENT_TYPE")
    end
  end

  @doc "Revokes a QR code."
  @spec revoke(Wallet.client(), String.t()) :: Wallet.result()
  def revoke(client, qr_id), do: Wallet.invoke(client, "revokeQr", params: %{"qrId" => qr_id})

  @doc "Decodes a scanned QR payload."
  @spec parse(Wallet.client(), String.t()) :: Wallet.result()
  def parse(client, payload), do: Wallet.invoke(client, "parseQr", body: %{"payload" => payload})
end
