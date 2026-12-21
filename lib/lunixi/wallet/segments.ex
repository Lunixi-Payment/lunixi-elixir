defmodule Lunixi.Wallet.Segments do
  @moduledoc """
  Customer groups (segments): list groups and members, add or remove up to
  1000 customers per request on a manually managed group (`/api/v1/wallet`).
  Permissions `wallet:segment:read` / `wallet:segment:write`.
  """
  alias Lunixi.Wallet

  @doc """
  Customer groups (`GET /segments`). Filter: `programId`.
  """
  @spec list(Wallet.client(), Wallet.fields()) :: Wallet.page()
  def list(client, filters \\ %{}), do: Wallet.page(client, "listSegments", query: filters)

  @doc """
  Members of a group, cursor paged (`GET /segments/:segmentId/members`).
  Filters: `limit` (1-200), `cursor`.
  """
  @spec list_members(Wallet.client(), String.t(), Wallet.fields()) :: Wallet.page()
  def list_members(client, segment_id, filters \\ %{}),
    do:
      Wallet.page(client, "listSegmentMembers",
        params: %{"segmentId" => segment_id},
        query: filters
      )

  @doc """
  Adds customers to a manually managed group
  (`POST /segments/:segmentId/members`). Body: `endUserIds` (1-1000),
  `reason` (3-400 characters). Row results `ADDED`, `ALREADY_MEMBER`,
  `NOT_FOUND`. The key is required.
  """
  @spec add_members(Wallet.client(), String.t(), Wallet.fields(), String.t()) :: Wallet.result()
  def add_members(client, segment_id, request, key),
    do:
      Wallet.invoke(client, "addSegmentMembers",
        params: %{"segmentId" => segment_id},
        body: request,
        idempotency_key: key
      )

  @doc """
  Removes customers from a manually managed group
  (`POST /segments/:segmentId/members/remove`). Body: `endUserIds` (1-1000),
  `reason`. Row results `REMOVED`, `NOT_MEMBER`. The key is required.
  """
  @spec remove_members(Wallet.client(), String.t(), Wallet.fields(), String.t()) ::
          Wallet.result()
  def remove_members(client, segment_id, request, key),
    do:
      Wallet.invoke(client, "removeSegmentMembers",
        params: %{"segmentId" => segment_id},
        body: request,
        idempotency_key: key
      )
end
