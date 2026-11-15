defmodule Lunixi.Wallet.Programs do
  @moduledoc "Wallet programs of the signing merchant (`/api/v1/wallet/programs`)."
  alias Lunixi.Wallet

  @doc "The wallet programs of the signing merchant (`GET /programs/me`)."
  @spec list_mine(Wallet.client()) :: Wallet.page()
  def list_mine(client), do: Wallet.page(client, "listMyPrograms")

  @doc """
  Sets the end user whose wallet collects the program's merchant payments
  (`PUT /programs/{programId}/collection-anchor`): optional
  `collectionEndUserId`, `reason`, `expectedVersion`. Leaving
  `collectionEndUserId` out clears the anchor.
  """
  @spec set_collection_anchor(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.result()
  def set_collection_anchor(client, program_id, request \\ %{}),
    do:
      Wallet.invoke(client, "setCollectionAnchor",
        params: %{"programId" => program_id},
        body: request
      )
end
