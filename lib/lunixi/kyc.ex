defmodule Lunixi.Kyc do
  @moduledoc """
  KYC, KYB and evidence sessions (`/api/v1/kyc`).

  Your server creates the session (`externalCustomerId` is your own user id,
  echoed on every webhook); the browser SDK then runs the capture with the
  publishable key. The `kyc.*` webhook (`Lunixi.Kyc.Events`) is the authority
  for the verification result.

  Bodies and filters are maps or keyword lists with the gateway's camelCase
  field names. Every call is checked against `Lunixi.Kyc.Values.routes/0`
  before anything is sent: an unknown field (`KYC_FIELD`), a missing required
  field (`KYC_REQUIRED`), a value outside its set or of the wrong type
  (`KYC_VALUE`) or an unknown filter (`KYC_FILTER`) returns
  `{:error, %Lunixi.Error{kind: :invalid}}`. A document image never appears
  in an error.

  Session calls return the envelope's `data` (`session`, `capturePolicy` …;
  no personal data comes back, only status, decision, risk and the achieved
  assurance). Lists return `{:ok, %Lunixi.Page{}}`; send `next_cursor` back
  as `cursor`.
  """

  alias Lunixi.{Page, Routes}
  alias Lunixi.Kyc.Values

  @type client :: GenServer.server()
  @type fields :: map() | keyword()
  @type result :: {:ok, term()} | {:error, Lunixi.Error.t()}
  @type page :: {:ok, Page.t()} | {:error, Lunixi.Error.t()}

  @doc """
  Creates a session: `subjectId`, `sessionType` (`KYC`, `KYB`, `EVIDENCE`,
  any case) and optional `externalCustomerId`, `customerMode`, one of
  `person` / `company` / `customer`, `jurisdiction`, `requiredDocumentTypes`,
  `primaryDocumentType`, `evidencePurpose`, `ttlMinutes` (1–1440),
  `metadata`. `person` / `company` are sent as `customer` with `customerType`
  `PERSON` / `COMPANY`; `metadata` (a map) is sent as `evidenceContextJson`.
  An `Idempotency-Key` (argument or the request's `idempotencyKey`; both
  given must agree) goes in the header and the body.
  """
  @spec create_session(client(), fields(), String.t() | nil) :: result()
  def create_session(client, request, key \\ nil),
    do: session(client, "createSession", request, key)

  @doc "One session."
  @spec get_session(client(), String.t()) :: result()
  def get_session(client, session_id), do: invoke(client, "getSession", params(session_id))

  @doc """
  Sessions. Filters: `limit`, `cursor` (`pageSize` / `pageToken` are read as
  the same). Anything else is refused (`KYC_FILTER`): the merchant list has
  no status or customer filter, and dropping one would return every session.
  """
  @spec list_sessions(client(), fields()) :: page()
  def list_sessions(client, filters \\ %{}) do
    with {:ok, query} <- Routes.checked(fn -> list_query(filters) end),
         do: client |> call("listSessions", query: query) |> Routes.route_page()
  end

  @doc "Sets the applicant jurisdiction (ISO country) of a server-created session."
  @spec set_jurisdiction(client(), String.t(), String.t()) :: result()
  def set_jurisdiction(client, session_id, jurisdiction),
    do: with_text(client, "setJurisdiction", session_id, "jurisdiction", jurisdiction)

  @doc "Sets the primary document: `PASSPORT`, `NATIONAL_ID`, `DRIVERS_LICENSE` or `RESIDENCE_PERMIT`."
  @spec set_primary_document(client(), String.t(), String.t()) :: result()
  def set_primary_document(client, session_id, document_type),
    do: with_text(client, "setPrimaryDocument", session_id, "documentType", document_type)

  @doc """
  Uploads a document from the server (most flows use the browser SDK):
  `documentType`, `fileBase64`, `mimeType` and optional `side`,
  `jurisdiction`, `metadataJson`, `idempotencyKey`.
  """
  @spec upload_document(client(), String.t(), fields()) :: result()
  def upload_document(client, session_id, document),
    do: invoke(client, "uploadDocument", params(session_id) ++ [body: document])

  @doc "The event timeline of a session (audit)."
  @spec timeline(client(), String.t()) :: result()
  def timeline(client, session_id), do: invoke(client, "timeline", params(session_id))

  @doc "Submits a session for verification."
  @spec submit(client(), String.t()) :: result()
  def submit(client, session_id), do: invoke(client, "submit", params(session_id))

  @doc "Sends a session to manual review. Options: `reasonCode`, `reasonDetail`."
  @spec manual_review(client(), String.t(), fields()) :: result()
  def manual_review(client, session_id, options \\ []) do
    with {:ok, body} <- Routes.checked(fn -> review_body(options) end),
         do: invoke(client, "manualReview", params(session_id) ++ [body: body])
  end

  @doc "Creates an `EVIDENCE` session (proof of X), optionally linked to a payment or order; same body as `create_session/3`."
  @spec evidence_request(client(), fields(), String.t() | nil) :: result()
  def evidence_request(client, request, key \\ nil),
    do: session(client, "evidenceRequest", request, key)

  @doc "Your KYC policy (required assurance, providers …)."
  @spec merchant_policy(client()) :: result()
  def merchant_policy(client), do: invoke(client, "merchantPolicy", [])

  @doc "Changes your KYC policy."
  @spec update_merchant_policy(client(), fields()) :: result()
  def update_merchant_policy(client, policy) do
    with {:ok, body} <- Routes.checked(fn -> request_map(policy) end),
         do: invoke(client, "updateMerchantPolicy", body: body)
  end

  @doc "Rotates the KYC webhook signing secret."
  @spec rotate_webhook_secret(client()) :: result()
  def rotate_webhook_secret(client), do: invoke(client, "rotateWebhookSecret", [])

  @doc "KYC webhook deliveries. Filters: `limit`, `status`."
  @spec webhook_outbox(client(), fields()) :: page()
  def webhook_outbox(client, filters \\ %{}),
    do: client |> call("webhookOutbox", query: filters) |> Routes.route_page()

  @doc "Retries a KYC webhook delivery."
  @spec retry_webhook_event(client(), String.t()) :: result()
  def retry_webhook_event(client, event_id),
    do: invoke(client, "retryWebhookEvent", params: %{"eventId" => event_id})

  @doc "Data erasure requests. Filters: `limit`, `status`."
  @spec erasure_requests(client(), fields()) :: page()
  def erasure_requests(client, filters \\ %{}),
    do: client |> call("erasureRequests", query: filters) |> Routes.route_page()

  @doc "True for a terminal session status (`APPROVED`, `REJECTED`, `MANUAL_REVIEW`, `EXPIRED`, `ABANDONED`, `CANCELLED`; any case)."
  @spec session_terminal?(term()) :: boolean()
  def session_terminal?(status) when is_binary(status),
    do: String.upcase(status) in Values.session_terminal_states()

  def session_terminal?(_), do: false

  @doc "The rank of an assurance level: `HIGH` 3, `SUBSTANTIAL` 2, `LOW` 1, anything else 0 (any case)."
  @spec assurance_rank(term()) :: 0..3
  def assurance_rank(level) when is_binary(level) do
    case String.upcase(level) do
      "HIGH" -> 3
      "SUBSTANTIAL" -> 2
      "LOW" -> 1
      _ -> 0
    end
  end

  def assurance_rank(_), do: 0

  @doc "True when the `achieved` assurance level meets or exceeds `required`."
  @spec assurance_meets?(term(), term()) :: boolean()
  def assurance_meets?(achieved, required),
    do: assurance_rank(achieved) >= assurance_rank(required)

  defp session(client, name, request, key) do
    with {:ok, {body, key}} <- Routes.checked(fn -> session_body(request, key) end),
         do: invoke(client, name, body: body, idempotency_key: key)
  end

  defp session_body(request, key) do
    plain = request_map(request)
    {person, plain} = Map.pop(plain, "person")
    {company, plain} = Map.pop(plain, "company")
    {metadata, plain} = Map.pop(plain, "metadata")

    {body, key} =
      plain |> Map.reject(fn {_, value} -> is_nil(value) end) |> Routes.with_idempotency_key(key)

    body =
      if Map.has_key?(body, "sessionType"),
        do:
          Map.put(
            body,
            "sessionType",
            Routes.value!(Values.session_types(), upcase(body["sessionType"]), "KYC_VALUE")
          ),
        else: body

    if Enum.count([person, company, body["customer"]], &(not is_nil(&1))) > 1,
      do: Routes.fail!("KYC_FIELD")

    body =
      cond do
        not is_nil(person) -> Map.put(body, "customer", customer("PERSON", person))
        not is_nil(company) -> Map.put(body, "customer", customer("COMPANY", company))
        true -> body
      end

    body = with_metadata(body, metadata)
    ttl = body["ttlMinutes"]

    if not is_nil(ttl) and
         not (is_integer(ttl) and ttl in 1..Values.session_ttl_max_minutes()),
       do: Routes.fail!("KYC_VALUE")

    types = body["requiredDocumentTypes"]

    if not is_nil(types) and not (is_list(types) and Enum.all?(types, &is_binary/1)),
      do: Routes.fail!("KYC_VALUE")

    {body, key}
  end

  defp customer(type, value) do
    if not (is_map(value) and not is_struct(value)), do: Routes.fail!("KYC_VALUE")
    Map.put(value, "customerType", type)
  end

  defp with_metadata(body, nil), do: body

  defp with_metadata(body, metadata) do
    if Map.has_key?(body, "evidenceContextJson"), do: Routes.fail!("KYC_FIELD")
    if not (is_map(metadata) and not is_struct(metadata)), do: Routes.fail!("KYC_VALUE")

    case Lunixi.JSON.encode(metadata) do
      {:ok, json} -> Map.put(body, "evidenceContextJson", json)
      _ -> Routes.fail!("KYC_VALUE")
    end
  end

  defp list_query(filters) do
    given =
      filters
      |> Routes.fields("KYC_FILTER")
      |> Map.reject(fn {_, value} -> is_nil(value) end)

    if Enum.any?(Map.keys(given), &(&1 not in ~w(limit cursor pageSize pageToken))),
      do: Routes.fail!("KYC_FILTER")

    %{
      "limit" => Map.get(given, "limit", given["pageSize"]),
      "cursor" => Map.get(given, "cursor", given["pageToken"])
    }
  end

  defp review_body(options) do
    options = request_map(options)

    if Enum.any?(Map.keys(options), &(&1 not in ~w(reasonCode reasonDetail))),
      do: Routes.fail!("KYC_FIELD")

    Map.new(options, fn {key, value} ->
      if is_nil(value) or is_binary(value), do: {key, value}, else: Routes.fail!("KYC_VALUE")
    end)
  end

  defp with_text(client, name, session_id, field, value) do
    with {:ok, text} <- Routes.checked(fn -> Routes.text!(value, "KYC_REQUIRED") end),
         do: invoke(client, name, params(session_id) ++ [body: %{field => text}])
  end

  defp upcase(value) when is_binary(value), do: String.upcase(value)
  defp upcase(value) when is_atom(value), do: value |> Atom.to_string() |> String.upcase()
  defp upcase(_), do: Routes.fail!("KYC_VALUE")

  defp request_map(request), do: Routes.fields(request, "KYC_REQUEST")
  defp params(session_id), do: [params: %{"sessionId" => session_id}]

  defp invoke(client, name, opts), do: client |> call(name, opts) |> Routes.data()

  defp call(client, name, opts),
    do: Routes.dispatch(client, %{code: "KYC"}, Values.route(name), opts)
end
