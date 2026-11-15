defmodule Lunixi.Wallet.Corporate do
  @moduledoc "Corporate accounts and their employees (`/api/v1/wallet/corporate-accounts`)."
  alias Lunixi.Wallet

  @doc "Creates a corporate account: `programId`, `code`, `name`, `ownerEndUserId` and optional `fundingCurrency`. The key is required."
  @spec create(Wallet.client(), Wallet.fields(), String.t()) :: Wallet.result()
  def create(client, request, key),
    do: Wallet.invoke(client, "createCorporateAccount", body: request, idempotency_key: key)

  @doc "Corporate accounts. Filters: `programId`, `status`, `limit`, `cursor`."
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}),
    do: Wallet.page(client, "listCorporateAccounts", query: filters)

  @doc "Every corporate account of `list/2` (a lazy `Stream`)."
  @spec iterate(Wallet.client(), Wallet.fields()) :: Enumerable.t()
  def iterate(client, filters \\ %{}), do: Wallet.stream(&list(client, &1), filters)

  @doc """
  Imports up to 1000 employees at once, all or nothing (a 422 writes
  nothing). Each row: `phone` and optional `displayName`,
  `externalCustomerId`, `kycRef`. The key is required.
  """
  @spec import_employees(Wallet.client(), String.t(), [Wallet.fields()], String.t()) ::
          Wallet.result()
  def import_employees(client, corporate_account_id, rows, key),
    do:
      Wallet.invoke(client, "importCorporateEmployees",
        params: %{"corporateAccountId" => corporate_account_id},
        body: %{"rows" => rows},
        idempotency_key: key
      )

  @doc "Offboards employees. Each row: `endUserId` or `externalCustomerId`; optional `reason` in `request`. The key is required."
  @spec offboard_employees(
          Wallet.client(),
          String.t(),
          [Wallet.fields()],
          String.t(),
          Wallet.fields()
        ) :: Wallet.result()
  def offboard_employees(client, corporate_account_id, rows, key, request \\ %{}) do
    with {:ok, body} <- Lunixi.Routes.checked(fn -> rows_body(rows, request) end) do
      Wallet.invoke(client, "offboardCorporateEmployees",
        params: %{"corporateAccountId" => corporate_account_id},
        body: body,
        idempotency_key: key
      )
    end
  end

  defp rows_body(rows, request),
    do: request |> Lunixi.Routes.fields("WALLET_REQUEST") |> Map.put("rows", rows)
end
