defmodule Lunixi.Identity.AgentRequest do
  @moduledoc false
  # Request checks of the agent routes (Lunixi.Identity.Agents,
  # Lunixi.Identity.AgentMandates).
  #
  # The rules mirror the gateway and identity validation of
  # `POST /api/v1/identity/agents/verify` and `/api/v1/identity/agent-mandates`
  # so that a request the gateway would refuse fails before it leaves the
  # process. A failed check is {:error, %Lunixi.Error{kind: :invalid}} whose
  # `fields` name the field path, never its value: signature headers,
  # customer and recipient references stay out of errors.
  #
  # Amounts are canonical minor-unit strings ("12500"); they are never turned
  # into numbers on the wire.

  alias Lunixi.{Error, Response, Routes}
  alias Lunixi.Identity.Values

  @idempotency_key ~r/\A[A-Za-z0-9._:-]{8,128}\z/
  @tool_name ~r/\A[A-Za-z0-9._:\/-]{1,128}\z/
  @agent_id ~r/\A[A-Za-z0-9._:\/@-]{1,128}\z/
  @method ~r/\A[A-Za-z]{1,16}\z/
  @currency ~r/\A[A-Z]{3}\z/
  # No leading or trailing whitespace, no line breaks (identity reference rule).
  @reference ~r/\A\S(?:[^\n\r\x{2028}\x{2029}]{0,254}\S)?\z/u
  @uuid ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i
  @max_signature_header 8192
  @max_authority 255
  @max_path 2048
  @max_cursor 512
  @max_reason 256
  @max_reference 256
  @max_recipients 50
  @max_count 1_000_000
  @max_page 100

  @signature_fields ~w(signature signatureInput signatureAgent method authority path query)
  @context_fields ~w(toolName productContext recipientRef)

  # ── Bodies ────────────────────────────────────────────────────────────────

  @doc false
  # Body of POST /api/v1/identity/agents/verify. `surface` and
  # `idempotencyKey` are required; `mandateId` needs `amount`; `amount` and
  # `currency` go together. Raises through Routes.fail!/2 (use Routes.checked/1).
  def verify_body(request) do
    body = closed(Routes.fields(request, "IDENTITY_REQUEST"), nil, Values.agent_verify_fields())

    out = %{
      "agentProof" => agent_proof(body["agentProof"]),
      "surface" => one_of(body["surface"], "surface", Values.agent_surfaces()),
      "idempotencyKey" =>
        text(body["idempotencyKey"], "idempotencyKey",
          pattern: @idempotency_key,
          required: true
        )
    }

    out =
      if given?(body["mandateId"]),
        do: Map.put(out, "mandateId", mandate_id!(body["mandateId"])),
        else: out

    has_amount = given?(body["amount"])

    if Map.has_key?(out, "mandateId") and not has_amount,
      do: Routes.fail!("IDENTITY_REQUIRED", ["amount"])

    if has_amount != given?(body["currency"]),
      do: Routes.fail!("IDENTITY_REQUIRED", [if(has_amount, do: "currency", else: "amount")])

    out =
      if has_amount do
        out
        |> Map.put("amount", amount(body["amount"], "amount"))
        |> Map.put(
          "currency",
          text(body["currency"], "currency", pattern: @currency, required: true)
        )
      else
        out
      end

    out
    |> put_given("subjectRef", reference(body["subjectRef"], "subjectRef"))
    |> put_given("context", verify_context(body["context"]))
    |> put_given("consume", consume(body["consume"]))
  end

  @doc false
  # Body of POST /api/v1/identity/agent-mandates. `perTransactionMax` cannot
  # exceed `totalMax` (compared exactly).
  def create_mandate_body(request) do
    body =
      closed(
        Routes.fields(request, "IDENTITY_REQUEST"),
        nil,
        Values.agent_mandate_create_fields()
      )

    subject = closed(body["subject"], "subject", ~w(type id))
    if subject["type"] != "account", do: Routes.fail!("IDENTITY_VALUE", ["subject.type"])

    subject_id =
      text(subject["id"], "subject.id",
        pattern: @reference,
        max: @max_reference,
        required: true
      )

    agent = closed(body["agent"], "agent", ~w(issuerId actorId))

    out_agent =
      put_given(
        %{
          "issuerId" =>
            text(agent["issuerId"], "agent.issuerId", pattern: @agent_id, required: true)
        },
        "actorId",
        text(agent["actorId"], "agent.actorId", pattern: @agent_id)
      )

    %{
      "subject" => %{"type" => "account", "id" => subject_id},
      "agent" => out_agent,
      "limits" => limits(body["limits"])
    }
    |> put_given("scope", if(Map.has_key?(body, "scope"), do: scope(body["scope"])))
    |> put_given("validFrom", instant(body["validFrom"], "validFrom", false))
    |> Map.put("validUntil", instant(body["validUntil"], "validUntil", true))
  end

  @doc false
  # Filters of GET /api/v1/identity/agent-mandates: limit (1-100), cursor, status.
  def mandate_list_query(filters) do
    query =
      if is_nil(filters),
        do: %{},
        else:
          closed(
            Routes.fields(filters, "IDENTITY_FILTER"),
            nil,
            ~w(limit cursor status),
            "IDENTITY_FILTER"
          )

    limit = query["limit"]

    if not is_nil(limit) and not (is_integer(limit) and limit in 1..@max_page),
      do: Routes.fail!("IDENTITY_FILTER", ["limit"])

    %{}
    |> put_given("limit", limit)
    |> put_given(
      "cursor",
      text(query["cursor"], "cursor", max: @max_cursor, code: "IDENTITY_FILTER")
    )
    |> put_given(
      "status",
      if(given?(query["status"]),
        do: one_of(query["status"], "status", Values.agent_mandate_statuses(), "IDENTITY_FILTER")
      )
    )
  end

  @doc false
  # Body of POST /api/v1/identity/agent-mandates/:mandateId/revoke: %{reason?}.
  def revoke_body(options) do
    options =
      if is_nil(options),
        do: %{},
        else: closed(Routes.fields(options, "IDENTITY_REQUEST"), nil, ~w(reason))

    put_given(%{}, "reason", text(options["reason"], "reason", max: @max_reason))
  end

  @doc false
  # A mandate id: the UUID the create call returned (trimmed).
  def mandate_id!(value) do
    trimmed = if is_binary(value), do: String.trim(value)

    if is_binary(trimmed) and Regex.match?(@uuid, trimmed),
      do: trimmed,
      else: Routes.fail!("IDENTITY_VALUE", ["mandateId"])
  end

  # ── Answers ───────────────────────────────────────────────────────────────

  @doc false
  # The agent routes can answer HTTP 200 with `success: false` (a mandate that
  # is not found: code identity.agent_mandate.not_found, meta.statusCode 404).
  # That is an {:error, %Lunixi.Error{kind: :api}} with the envelope's status
  # and code instead of an empty value.
  def reject_failure({:ok, %Response{envelope: %{"success" => false} = envelope} = response}) do
    status =
      case envelope["meta"] do
        %{"statusCode" => code} when is_integer(code) and code in 0..999 -> code
        _ -> 0
      end

    code = envelope["code"]

    {:error,
     %Error{
       kind: :api,
       status: status,
       request_id: response.request_id,
       code:
         if(is_binary(code) and Regex.match?(~r/\A[A-Za-z0-9_.:-]{1,128}\z/, code),
           do: code,
           else: "HTTP_ERROR"
         )
     }}
  end

  def reject_failure(result), do: result

  # ── Parts ─────────────────────────────────────────────────────────────────

  # `agentProof`: only an HTTP message signature forwarded exactly as it
  # reached your server. None (or an empty map) means "no proof".
  defp agent_proof(nil), do: %{}

  defp agent_proof(value) do
    if is_map(value) and not is_struct(value) and not is_nil(value["botTrust"]),
      do: Routes.fail!("IDENTITY_AGENT_PROOF_TYPE_UNSUPPORTED", ["agentProof.botTrust"])

    proof = closed(value, "agentProof", ~w(httpSignature botTrust))

    case proof["httpSignature"] do
      nil -> %{}
      signature -> %{"httpSignature" => http_signature(signature)}
    end
  end

  defp http_signature(value) do
    proof = closed(value, "agentProof.httpSignature", @signature_fields)

    headers =
      Enum.reduce(~w(signature signatureInput signatureAgent), %{}, fn header, acc ->
        put_given(
          acc,
          header,
          text(proof[header], "agentProof.httpSignature." <> header, max: @max_signature_header)
        )
      end)

    path =
      text(proof["path"], "agentProof.httpSignature.path", max: @max_path, required: true)

    if not String.starts_with?(path, "/"),
      do: Routes.fail!("IDENTITY_VALUE", ["agentProof.httpSignature.path"])

    query =
      case text(proof["query"], "agentProof.httpSignature.query", max: @max_path) do
        "?" <> rest -> rest
        other -> other
      end

    headers
    |> Map.put(
      "method",
      proof["method"]
      |> text("agentProof.httpSignature.method", pattern: @method, required: true)
      |> String.upcase()
    )
    |> Map.put(
      "authority",
      text(proof["authority"], "agentProof.httpSignature.authority",
        max: @max_authority,
        required: true
      )
    )
    |> Map.put("path", path)
    |> put_given("query", query)
  end

  defp verify_context(nil), do: nil

  defp verify_context(value) do
    context = closed(value, "context", @context_fields)

    out =
      %{}
      |> put_given("toolName", text(context["toolName"], "context.toolName", pattern: @tool_name))
      |> put_given(
        "productContext",
        if(given?(context["productContext"]),
          do:
            one_of(
              context["productContext"],
              "context.productContext",
              Values.agent_product_contexts()
            )
        )
      )
      |> put_given("recipientRef", reference(context["recipientRef"], "context.recipientRef"))

    if out == %{}, do: nil, else: out
  end

  defp consume(nil), do: nil
  defp consume(value) when is_boolean(value), do: value
  defp consume(_), do: Routes.fail!("IDENTITY_VALUE", ["consume"])

  defp limits(value) do
    limits = closed(value, "limits", ~w(perTransactionMax totalMax currency maxCount))
    per_transaction = amount(limits["perTransactionMax"], "limits.perTransactionMax")
    total = amount(limits["totalMax"], "limits.totalMax")

    if String.to_integer(per_transaction) > String.to_integer(total),
      do: Routes.fail!("IDENTITY_VALUE", ["limits.perTransactionMax"])

    count = limits["maxCount"]

    if not is_nil(count) and not (is_integer(count) and count in 1..@max_count),
      do: Routes.fail!("IDENTITY_VALUE", ["limits.maxCount"])

    %{
      "perTransactionMax" => per_transaction,
      "totalMax" => total,
      "currency" =>
        text(limits["currency"], "limits.currency", pattern: @currency, required: true)
    }
    |> put_given("maxCount", count)
  end

  defp scope(value) do
    scope = closed(value, "scope", ~w(productContexts recipientRefs))
    contexts = Values.agent_product_contexts()

    %{}
    |> put_given(
      "productContexts",
      list(scope["productContexts"], "scope.productContexts", length(contexts), fn entry, path ->
        one_of(entry, path, contexts)
      end)
    )
    |> put_given(
      "recipientRefs",
      list(scope["recipientRefs"], "scope.recipientRefs", @max_recipients, fn entry, path ->
        text(entry, path, pattern: @reference, max: @max_reference, required: true)
      end)
    )
  end

  defp list(nil, _path, _max, _check), do: nil

  defp list(value, path, max, check) do
    if not is_list(value) or length(value) > max, do: Routes.fail!("IDENTITY_VALUE", [path])

    value
    |> Enum.with_index()
    |> Enum.map(fn {entry, index} -> check.(entry, "#{path}[#{index}]") end)
  end

  # ISO 8601 text (a DateTime or Date value arrives here as ISO 8601 text).
  defp instant(value, path, required) do
    case text(value, path, max: 40, required: required) do
      nil ->
        nil

      text ->
        valid =
          match?({:ok, _, _}, DateTime.from_iso8601(text)) or
            match?({:ok, _}, NaiveDateTime.from_iso8601(text)) or
            match?({:ok, _}, Date.from_iso8601(text))

        if valid, do: text, else: Routes.fail!("IDENTITY_VALUE", [path])
    end
  end

  defp reference(value, path), do: text(value, path, pattern: @reference, max: @max_reference)

  defp amount(value, path) do
    if Lunixi.Money.valid?(value, true), do: value, else: Routes.fail!("MONEY_STRING", [path])
  end

  defp one_of(value, path, allowed, code \\ "IDENTITY_VALUE"),
    do: if(value in allowed, do: value, else: Routes.fail!(code, [path]))

  # Text: nil when missing / nil / ""; otherwise a string of at most `max`
  # characters matching `pattern`.
  defp text(value, path, opts) do
    code = Keyword.get(opts, :code, "IDENTITY_VALUE")

    cond do
      not given?(value) ->
        if Keyword.get(opts, :required, false), do: Routes.fail!("IDENTITY_REQUIRED", [path])
        nil

      not is_binary(value) ->
        Routes.fail!(code, [path])

      String.length(value) > Keyword.get(opts, :max, :infinity) ->
        Routes.fail!(code, [path])

      Keyword.has_key?(opts, :pattern) and not Regex.match?(opts[:pattern], value) ->
        Routes.fail!(code, [path])

      true ->
        value
    end
  end

  # A map with only the `allowed` keys (nil members dropped). `path` names the
  # map in errors (nil for the request itself).
  defp closed(value, path, allowed, code \\ "IDENTITY_FIELD") do
    if not (is_map(value) and not is_struct(value)),
      do:
        Routes.fail!(if(is_nil(path), do: "IDENTITY_REQUEST", else: "IDENTITY_VALUE"), [
          path || "request"
        ])

    Enum.reduce(value, %{}, fn {key, entry}, acc ->
      if key not in allowed, do: Routes.fail!(code, [join(path, key)])
      if is_nil(entry), do: acc, else: Map.put(acc, key, entry)
    end)
  end

  defp join(nil, key), do: to_string(key)
  defp join(path, key), do: "#{path}.#{key}"

  defp given?(value), do: value not in [nil, ""]

  defp put_given(map, _key, nil), do: map
  defp put_given(map, key, value), do: Map.put(map, key, value)
end
