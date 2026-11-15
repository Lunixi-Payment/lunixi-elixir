defmodule Lunixi.Subscriptions.Portal do
  @moduledoc """
  The customer portal. Embedded: `create_sdk_session/4` mints an
  origin-bound session for the browser portal SDK (`origin` must be on your
  allow-list). Hosted: `create_portal_link/3` returns a link whose `token`
  opens the hosted portal (`Lunixi.Subscriptions.portal_url/2`); the customer
  verifies with a one-time code.

  The link and settings routes live under `/api/panel/v1/subscriptions/portal`.
  """
  alias Lunixi.{Routes, Subscriptions}
  alias Lunixi.Subscriptions.Values

  @doc """
  An embedded portal session for `customer_id` at `origin`. Options:
  `sdkMode` (`FULL`, `HEADLESS`, `HYBRID`) and `portalLinkId`. Returns
  `portalToken`, `sessionProof`, `proofNonce`, `proofExpiresAt` … (read from
  the envelope root and `data`; `nonce` / `expiresAt` are copied to
  `proofNonce` / `proofExpiresAt` when those are missing); hand those four to
  the browser.
  """
  @spec create_sdk_session(
          Subscriptions.client(),
          String.t(),
          String.t(),
          Subscriptions.fields()
        ) :: Subscriptions.result()
  def create_sdk_session(client, customer_id, origin, options \\ []) do
    with {:ok, body} <- Routes.checked(fn -> session_body(customer_id, origin, options) end),
         {:ok, session} <-
           client
           |> Routes.dispatch(
             Subscriptions.product(),
             Values.route("portal.createSdkSession"),
             body: body
           )
           |> Routes.merged() do
      {:ok,
       session
       |> alias_field("proofNonce", "nonce")
       |> alias_field("proofExpiresAt", "expiresAt")}
    end
  end

  @doc """
  A hosted portal link for `customer_id`. Options: `allowedPlanIds`,
  `defaultPlanId`, `permissions`, `sessionDurationMinutes`, `expiresAt`,
  `requireEmailVerification` …
  """
  @spec create_portal_link(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def create_portal_link(client, customer_id, options \\ %{}) do
    with {:ok, body} <-
           Routes.checked(fn ->
             options
             |> Subscriptions.request_map()
             |> Map.put(
               "customerId",
               Routes.text!(customer_id, Subscriptions.code("REQUIRED"))
             )
           end),
         do: Subscriptions.invoke(client, "portal.createPortalLink", body: body)
  end

  @doc "Portal links. Filters: `customerId`, `status`, `limit`."
  @spec list_links(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.page()
  def list_links(client, filters \\ %{}),
    do: Subscriptions.page(client, "portal.listLinks", query: filters)

  @doc "One portal link."
  @spec get_link(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def get_link(client, link_id),
    do: Subscriptions.invoke(client, "portal.getLink", params: params(link_id))

  @doc "Changes a portal link."
  @spec update_link(Subscriptions.client(), String.t(), Subscriptions.fields()) ::
          Subscriptions.result()
  def update_link(client, link_id, changes),
    do: Subscriptions.changes(client, "portal.updateLink", params(link_id), changes)

  @doc "Revokes a portal link, optional `reason`."
  @spec revoke_link(Subscriptions.client(), String.t(), String.t() | nil) ::
          Subscriptions.result()
  def revoke_link(client, link_id, reason \\ nil) do
    with {:ok, body} <-
           Routes.checked(fn -> %{"reason" => Subscriptions.optional_text(reason)} end),
         do:
           Subscriptions.invoke(client, "portal.revokeLink", params: params(link_id), body: body)
  end

  @doc "The activity of a portal link."
  @spec link_activity(Subscriptions.client(), String.t()) :: Subscriptions.result()
  def link_activity(client, link_id),
    do: Subscriptions.invoke(client, "portal.linkActivity", params: params(link_id))

  @doc "Emails a portal invite: `customerId`, optional `email`, `allowedPlanIds` …"
  @spec send_invite(Subscriptions.client(), Subscriptions.fields()) :: Subscriptions.result()
  def send_invite(client, invite),
    do: Subscriptions.changes(client, "portal.sendInvite", %{}, invite)

  @doc "The portal settings (branding, allowed origins)."
  @spec get_settings(Subscriptions.client()) :: Subscriptions.result()
  def get_settings(client), do: Subscriptions.invoke(client, "portal.getSettings")

  @doc "Replaces the portal settings."
  @spec update_settings(Subscriptions.client(), Subscriptions.fields()) ::
          Subscriptions.result()
  def update_settings(client, settings),
    do: Subscriptions.changes(client, "portal.updateSettings", %{}, settings)

  defp params(link_id), do: %{"linkId" => link_id}

  defp session_body(customer_id, origin, options) do
    options = Subscriptions.request_map(options)

    if Enum.any?(Map.keys(options), &(&1 not in ~w(sdkMode portalLinkId))),
      do: Routes.fail!(Subscriptions.code("FIELD"))

    sdk_mode = if options["sdkMode"] in [nil, ""], do: nil, else: options["sdkMode"]

    if not is_nil(sdk_mode),
      do: Routes.value!(Values.portal_sdk_modes(), sdk_mode, Subscriptions.code("VALUE"))

    %{
      "customerId" => Routes.text!(customer_id, Subscriptions.code("REQUIRED")),
      "origin" => Routes.text!(origin, Subscriptions.code("REQUIRED")),
      "sdkMode" => sdk_mode,
      "portalLinkId" => blank_to_nil(Subscriptions.optional_text(options["portalLinkId"]))
    }
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp alias_field(session, field, from) do
    if is_nil(session[field]) and not is_nil(session[from]),
      do: Map.put(session, field, session[from]),
      else: session
  end
end
