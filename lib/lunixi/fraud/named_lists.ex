defmodule Lunixi.Fraud.NamedLists do
  @moduledoc """
  Named lists (`/api/v1/fraud/named-lists`), referenced in rule values as
  `@list:<slug>`.

  Needs the `fraud:manage_lists` permission. Writes take `actor_id`, sent as
  `X-Actor-Id` (the person in your organization making the change, 1–64
  characters of letters, digits and `. _ @ + -`) and written to the audit log;
  an invalid one returns code `ACTOR_ID` before any request. Changes reach
  decisions within seconds; flows do not need to be republished. Ready-made
  lists (`scope: "platform"`, `readOnly: true`) can be read but not changed.

  Maps use the gateway's camelCase names (string or atom keys). Input that
  breaks the rules returns `{:error, %Lunixi.Error{kind: :invalid}}` before
  sending, with `fields` naming the offending path:

    * `NAMED_LIST_ID`: the list id is not a UUID
    * `NAMED_LIST_OBJECT`: a list, change or item is not a map
    * `NAMED_LIST_FIELD`: an unknown field (see `Lunixi.Fraud.NamedListValues`)
    * `NAMED_LIST_VALUE`: a bad slug, label, value kind, description, value,
      note, `expiresAt`, page size or item id
    * `NAMED_LIST_SIZE`: fewer than 1 or more than 5,000 entries in one call
  """

  alias Lunixi.{Client, Error}
  alias Lunixi.Fraud.NamedListValues

  @path "/api/v1/fraud/named-lists"
  @actor_pattern ~r/\A[A-Za-z0-9._@+-]{1,64}\z/
  @uuid ~r/\A[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\z/

  @type client :: GenServer.server()
  @type result :: {:ok, Lunixi.Response.t()} | {:error, Error.t()}

  @doc """
  Your lists and the platform's ready-made lists; `data["lists"]` holds them.
  Pass `include_archived: true` to include archived lists.
  """
  @spec list(client(), keyword()) :: result()
  def list(client, opts \\ []) do
    query =
      if Keyword.get(opts, :include_archived, false),
        do: %{"includeArchived" => "true"},
        else: %{}

    Client.request(client, :get, @path, query: query)
  end

  @doc "Creates a list (`slug`, `label`, `valueKind`, optional `description`). The slug and value kind cannot be changed later."
  @spec create(client(), map(), String.t()) :: result()
  def create(client, list, actor_id) do
    write(client, :post, fn -> {@path, check_create(list)} end, actor_id)
  end

  @doc "Changes the `label` and/or `description`."
  @spec update(client(), String.t(), map(), String.t()) :: result()
  def update(client, list_id, changes, actor_id) do
    write(client, :patch, fn -> {list_path(list_id), check_update(changes)} end, actor_id)
  end

  @doc """
  Archives a list. A list used by a flow or rule group that is not archived is
  refused with 409 `fraud.named_list.in_use` (`details.usage`).
  """
  @spec archive(client(), String.t(), String.t()) :: result()
  def archive(client, list_id, actor_id) do
    write(client, :delete, fn -> {list_path(list_id), nil} end, actor_id)
  end

  @doc """
  One page of a list's values: `list`, `items`, `total`, `limit`, `offset`.
  Filters: `limit` (1–500, default 50), `offset`, `search` (an exact value).
  Personal data kinds are returned masked.
  """
  @spec list_items(client(), String.t(), map() | keyword()) :: result()
  def list_items(client, list_id, filters \\ %{}) do
    guarded(fn ->
      path = list_path(list_id) <> "/items"
      Client.request(client, :get, path, query: items_query(filters))
    end)
  end

  @doc """
  Adds up to 5,000 values (`value`, optional `note`, `expiresAt`). Values
  already on the list are reported, not rewritten. Every row comes back with a
  `verdict` (`new`, `already_listed`, `duplicate_in_request`, `invalid`) and,
  when invalid, a `reason`. With `dry_run: true` nothing is written.
  """
  @spec add_items(client(), String.t(), [map()], String.t(), keyword()) :: result()
  def add_items(client, list_id, items, actor_id, opts \\ []) do
    write(
      client,
      :post,
      fn ->
        body = %{"items" => check_items(items)}
        body = if Keyword.get(opts, :dry_run), do: Map.put(body, "dryRun", true), else: body
        {list_path(list_id) <> "/items", body}
      end,
      actor_id
    )
  end

  @doc """
  Removes values by value and/or by item id (up to 5,000 together):
  `%{values: [...], itemIds: [...]}`. Returns `removed`, `notFound`,
  `invalid`, `listVersion`, `itemCount`.
  """
  @spec remove_items(client(), String.t(), map(), String.t()) :: result()
  def remove_items(client, list_id, selection, actor_id) do
    write(
      client,
      :post,
      fn -> {list_path(list_id) <> "/items/remove", check_remove(selection)} end,
      actor_id
    )
  end

  defp write(client, method, build, actor_id) do
    with {:ok, actor} <- actor(actor_id) do
      guarded(fn -> send_write(client, method, build.(), actor) end)
    end
  end

  defp send_write(client, method, {path, nil}, actor),
    do: Client.request(client, method, path, actor_id: actor)

  defp send_write(client, method, {path, body}, actor),
    do: Client.request(client, method, path, body: body, actor_id: actor)

  defp guarded(fun) do
    fun.()
  catch
    {:named_list, code, path} -> Error.invalid(code, [path])
  end

  defp actor(actor_id) when is_binary(actor_id) do
    actor = String.trim(actor_id)
    if Regex.match?(@actor_pattern, actor), do: {:ok, actor}, else: Error.invalid("ACTOR_ID")
  end

  defp actor(_), do: Error.invalid("ACTOR_ID")

  defp list_path(list_id) when is_binary(list_id) do
    if Regex.match?(@uuid, list_id),
      do: @path <> "/" <> list_id,
      else: fail("NAMED_LIST_ID", "listId")
  end

  defp list_path(_), do: fail("NAMED_LIST_ID", "listId")

  defp check_create(list) do
    list = object(list, "list")
    unknown(list, NamedListValues.create_fields(), "")

    unless is_binary(list["slug"]) and Regex.match?(NamedListValues.slug_pattern(), list["slug"]),
      do: fail("NAMED_LIST_VALUE", "slug")

    unless is_binary(list["label"]) and String.trim(list["label"]) != "",
      do: fail("NAMED_LIST_VALUE", "label")

    text(list, "label", :label_length, "")

    unless list["valueKind"] in NamedListValues.value_kinds(),
      do: fail("NAMED_LIST_VALUE", "valueKind")

    text(list, "description", :description_length, "")
    list
  end

  defp check_update(changes) do
    changes = object(changes, "changes")
    if changes == %{}, do: fail("NAMED_LIST_VALUE", "changes")
    unknown(changes, NamedListValues.update_fields(), "")
    text(changes, "label", :label_length, "")
    text(changes, "description", :description_length, "")
    changes
  end

  defp check_items(items) when is_list(items) do
    size(length(items), "items")

    items
    |> Enum.with_index()
    |> Enum.map(fn {item, index} ->
      where = "items[#{index}]"
      item = object(item, where)
      unknown(item, NamedListValues.item_fields(), where <> ".")
      value = item["value"]

      unless is_binary(value) and value != "" and
               String.length(value) <= limit(:value_length),
             do: fail("NAMED_LIST_VALUE", where <> ".value")

      text(item, "note", :note_length, where <> ".")
      expires_at(item, where <> ".expiresAt")
      item
    end)
  end

  defp check_items(_), do: fail("NAMED_LIST_OBJECT", "items")

  defp expires_at(%{"expiresAt" => at}, path) do
    valid = is_binary(at) and match?({:ok, _, _}, DateTime.from_iso8601(at))
    if not valid, do: fail("NAMED_LIST_VALUE", path)
  end

  defp expires_at(_item, _path), do: :ok

  defp check_remove(selection) do
    selection = object(selection, "selection")
    unknown(selection, NamedListValues.remove_fields(), "")

    body =
      for key <- NamedListValues.remove_fields(), Map.has_key?(selection, key), into: %{} do
        entries = selection[key]

        unless is_list(entries) and Enum.all?(entries, &(is_binary(&1) and &1 != "")),
          do: fail("NAMED_LIST_VALUE", key)

        if key == "itemIds" and not Enum.all?(entries, &Regex.match?(@uuid, &1)),
          do: fail("NAMED_LIST_VALUE", key)

        {key, entries}
      end

    size(body |> Map.values() |> Enum.map(&length/1) |> Enum.sum(), "values")
    body
  end

  defp items_query(filters) do
    filters = object(filters, "filters")
    unknown(filters, ~w(limit offset search), "")

    Enum.reduce(filters, %{}, fn
      {"limit", n}, acc when is_integer(n) and n >= 1 ->
        if n > limit(:page_size_max),
          do: fail("NAMED_LIST_VALUE", "limit"),
          else: Map.put(acc, "limit", n)

      {"offset", n}, acc when is_integer(n) and n >= 0 ->
        Map.put(acc, "offset", n)

      {"search", ""}, acc ->
        acc

      {"search", s}, acc when is_binary(s) ->
        if String.length(s) > limit(:value_length),
          do: fail("NAMED_LIST_VALUE", "search"),
          else: Map.put(acc, "search", s)

      {key, _}, _ ->
        fail("NAMED_LIST_VALUE", key)
    end)
  end

  defp size(count, path) do
    if count < 1 or count > limit(:items_per_call), do: fail("NAMED_LIST_SIZE", path)
  end

  defp text(object, field, limit_key, prefix) do
    case Map.fetch(object, field) do
      {:ok, value} when is_binary(value) ->
        if String.length(value) > limit(limit_key), do: fail("NAMED_LIST_VALUE", prefix <> field)

      {:ok, _} ->
        fail("NAMED_LIST_VALUE", prefix <> field)

      :error ->
        :ok
    end
  end

  defp limit(key), do: NamedListValues.limits()[key]

  # A map (or keyword list) with string keys (atom keys are converted).
  defp object(value, where) when is_list(value) do
    if Keyword.keyword?(value),
      do: object(Map.new(value), where),
      else: fail("NAMED_LIST_OBJECT", where)
  end

  defp object(value, _where) when is_map(value) and not is_struct(value),
    do: Map.new(value, fn {key, entry} -> {key_text(key), entry} end)

  defp object(_, where), do: fail("NAMED_LIST_OBJECT", where)

  defp key_text(key) when is_atom(key), do: Atom.to_string(key)
  defp key_text(key) when is_binary(key), do: key
  defp key_text(key), do: inspect(key)

  defp unknown(object, allowed, prefix) do
    case Enum.find(Map.keys(object), &(&1 not in allowed)) do
      nil -> :ok
      key -> fail("NAMED_LIST_FIELD", prefix <> key)
    end
  end

  defp fail(code, path), do: throw({:named_list, code, path})
end
