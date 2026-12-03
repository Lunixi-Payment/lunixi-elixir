defmodule Lunixi.Sanction.Values do
  @moduledoc """
  Sanction screening route table and value sets (`/api/v1/sanction`).

  `routes/0` is the single description of every sanction route an API key
  can reach: the HTTP method, the path template, whether the route is a
  screening (`screening: true`: the answer must say `status: "success"`
  to be read), the body fields (`required`, `optional`, `any_of`: at least
  one of them present) and the query parameters. It is the same table as the
  other Lunixi SDKs and the shared catalog. The gateway passes the body to
  the sanction service, which silently drops an unknown field, so
  `Lunixi.Sanction` refuses one before anything is sent.

  Not listed on purpose: the screening report PDF (panel session only), the
  deny-list write and the analyst decision, approval and assignment routes
  (an API key does not carry their permissions) and the list-source syncs.
  """

  @routes %{
    "screenName" => %{
      method: "POST",
      path: "/api/v1/sanction/screening/name",
      screening: true,
      required: ~w(name),
      optional:
        ~w(subjectType country dateOfBirth identifiers riskDomains mode threshold customerReference
           nationality residenceCountry registrationCountry)
    },
    "screenWallet" => %{
      method: "POST",
      path: "/api/v1/sanction/screening/wallet",
      screening: true,
      required: ~w(walletAddress),
      optional: ~w(chain mode customerReference)
    },
    "screenWebsite" => %{
      method: "POST",
      path: "/api/v1/sanction/screening/website",
      screening: true,
      required: ~w(website),
      optional: ~w(customerReference)
    },
    "screenAccount" => %{
      method: "POST",
      path: "/api/v1/sanction/screening/account",
      screening: true,
      required: ~w(accountValue accountScheme),
      optional: ~w(providerCode productChannel customerReference)
    },
    "screenTransaction" => %{
      method: "POST",
      path: "/api/v1/sanction/screening/transaction",
      screening: true,
      required: [],
      optional:
        ~w(transactionType direction amount currency channel occurredAt parties accounts metadataJson),
      any_of: ~w(parties accounts)
    },
    "screenPublicProcurementBan" => %{
      method: "POST",
      path: "/api/v1/sanction/intelligence/public-procurement-ban",
      screening: true,
      required: [],
      optional:
        ~w(entityName tckn vkn entityType onlyActive limit customerReference productChannel),
      any_of: ~w(entityName tckn vkn)
    },
    "screenAdverseMedia" => %{
      method: "POST",
      path: "/api/v1/sanction/intelligence/adverse-media",
      screening: true,
      required: [],
      optional:
        ~w(entityName entityType tckn vkn countryCode limit onlyActive customerReference productChannel)
    },
    "evaluateBehavioralAlert" => %{
      method: "POST",
      path: "/api/v1/sanction/intelligence/behavioral-alert",
      screening: true,
      required: [],
      optional:
        ~w(subjectReference customerReference productChannel velocityScore unusualPattern countryRiskLevel metadataJson)
    },
    "listScreeningHistory" => %{
      method: "GET",
      path: "/api/v1/sanction/screening/history",
      screening: false,
      query: ~w(limit cursor)
    },
    "registerMonitoring" => %{
      method: "POST",
      path: "/api/v1/sanction/monitoring/register",
      screening: false,
      required: ~w(externalCustomerId),
      optional: ~w(subjectType profileJson frequency riskDomainScope)
    },
    "listMonitoringAlerts" => %{
      method: "GET",
      path: "/api/v1/sanction/monitoring/alerts",
      screening: false,
      query: ~w(status limit cursor includeTotal)
    },
    "listMonitoredEntities" => %{
      method: "GET",
      path: "/api/v1/sanction/monitoring/entities",
      screening: false,
      query: ~w(activeOnly limit cursor includeTotal)
    },
    "listMonitoringMatches" => %{
      method: "GET",
      path: "/api/v1/sanction/monitoring/matches",
      screening: false,
      query: ~w(status limit cursor)
    },
    "getDatasetFreshness" => %{
      method: "GET",
      path: "/api/v1/sanction/monitoring/dataset-freshness",
      screening: false
    },
    "searchEntities" => %{
      method: "GET",
      path: "/api/v1/sanction/intelligence/entity-search",
      screening: false,
      query: ~w(q limit)
    },
    "getEntityProfile" => %{
      method: "GET",
      path: "/api/v1/sanction/intelligence/entity-profiles/:entityId",
      screening: false,
      query: ~w(screeningRequestId)
    },
    "getEntityGraph" => %{
      method: "GET",
      path: "/api/v1/sanction/intelligence/entity-graph/:entityId",
      screening: false,
      query: ~w(depth)
    },
    "getIndirectExposure" => %{
      method: "GET",
      path: "/api/v1/sanction/intelligence/indirect-exposure/:entityId",
      screening: false,
      query: ~w(maxDepth entityIds)
    },
    "getOwnershipAggregation" => %{
      method: "GET",
      path: "/api/v1/sanction/intelligence/ownership-aggregation/:entityId",
      screening: false,
      query: ~w(depth entityIds)
    },
    "listBlacklistEntries" => %{
      method: "GET",
      path: "/api/v1/sanction/blacklist",
      screening: false,
      query: ~w(limit cursor)
    },
    # Bulk screening: writes need sanction:batch_screen and X-Actor-Id
    # (`actor_id: true`), reads sanction:batch_view.
    "listCatalog" => %{
      method: "GET",
      path: "/api/v1/sanction/lists",
      screening: false,
      query: ~w(riskDomain)
    },
    "createBatch" => %{
      method: "POST",
      path: "/api/v1/sanction/batches",
      screening: false,
      actor_id: true,
      idempotency_key: true,
      required: ~w(name),
      optional: ~w(retentionDays defaultSubjectType listScope headlineGroups)
    },
    "createBatchUploadSession" => %{
      method: "POST",
      path: "/api/v1/sanction/batches/:batchId/upload-session",
      screening: false,
      actor_id: true,
      required: ~w(fileName contentType bytes sha256),
      optional: []
    },
    "completeBatchUpload" => %{
      method: "POST",
      path: "/api/v1/sanction/batches/:batchId/upload-complete",
      screening: false,
      actor_id: true,
      required: ~w(uploadId parts),
      optional: []
    },
    "appendBatchRows" => %{
      method: "POST",
      path: "/api/v1/sanction/batches/:batchId/rows",
      screening: false,
      actor_id: true,
      required: ~w(chunkNo rows),
      optional: []
    },
    "setBatchColumnMapping" => %{
      method: "POST",
      path: "/api/v1/sanction/batches/:batchId/column-mapping",
      screening: false,
      actor_id: true,
      required: ~w(mapping),
      optional: ~w(defaultSubjectType)
    },
    "getBatchValidation" => %{
      method: "GET",
      path: "/api/v1/sanction/batches/:batchId/validation",
      screening: false
    },
    "getBatchEstimate" => %{
      method: "GET",
      path: "/api/v1/sanction/batches/:batchId/estimate",
      screening: false
    },
    "submitBatch" => %{
      method: "POST",
      path: "/api/v1/sanction/batches/:batchId/submit",
      screening: false,
      actor_id: true,
      required: ~w(confirmEstimate estimateAmountMinor),
      optional: []
    },
    "cancelBatch" => %{
      method: "POST",
      path: "/api/v1/sanction/batches/:batchId/cancel",
      screening: false,
      actor_id: true,
      required: [],
      optional: ~w(reason)
    },
    "listBatches" => %{
      method: "GET",
      path: "/api/v1/sanction/batches",
      screening: false,
      query: ~w(limit cursor status)
    },
    "getBatch" => %{
      method: "GET",
      path: "/api/v1/sanction/batches/:batchId",
      screening: false
    },
    "listBatchResults" => %{
      method: "GET",
      path: "/api/v1/sanction/batches/:batchId/results",
      screening: false,
      query: ~w(limit cursor decision tier group listId basis customerReference status)
    },
    "getBatchResultRow" => %{
      method: "GET",
      path: "/api/v1/sanction/batches/:batchId/results/:rowNo",
      screening: false
    },
    "getBatchReportUrl" => %{
      method: "GET",
      path: "/api/v1/sanction/batches/:batchId/reports/:format",
      screening: false,
      query: ~w(lang)
    },
    "eraseBatch" => %{
      method: "DELETE",
      path: "/api/v1/sanction/batches/:batchId",
      screening: false,
      actor_id: true,
      required: [],
      optional: ~w(reason)
    },
    "getBatchErasureCertificate" => %{
      method: "GET",
      path: "/api/v1/sanction/batches/:batchId/erasure-certificate",
      screening: false
    }
  }

  @nested %{
    "screenName.identifiers" => %{required: ~w(type value), optional: []},
    "screenTransaction.parties" => %{
      required: ~w(name),
      optional: ~w(role subjectType countryCode customerId dateOfBirth nationalId)
    },
    "screenTransaction.accounts" => %{
      required: ~w(accountType value),
      optional: ~w(role providerCode chain)
    },
    "createBatch.headlineGroups" => %{required: ~w(id listIds), optional: ~w(labelTr labelEn)},
    "completeBatchUpload.parts" => %{required: ~w(partNo etag), optional: []},
    "appendBatchRows.rows" => %{
      required: ~w(name),
      optional:
        ~w(subjectType dateOfBirth country identifiers customerReference nationality residenceCountry registrationCountry)
    }
  }

  @risk_domains ~w(sanctions pep rca wanted regulatory debarment ownership vessel securities)
  @screen_modes ~w(sanctions_only sanctions_pep full_risk)
  @wallet_screen_modes ~w(wallet_sanctions wallet_risk wallet_full_aml)
  @subject_types ~w(person organization)

  @value_sets %{
    "screenName.riskDomains" => @risk_domains,
    "screenName.mode" => @screen_modes,
    "screenName.subjectType" => @subject_types,
    "screenWallet.mode" => @wallet_screen_modes,
    "registerMonitoring.subjectType" => @subject_types,
    "registerMonitoring.riskDomainScope" => @risk_domains,
    "createBatch.defaultSubjectType" => @subject_types,
    # A row's subject type; the gateway checks it (listed for the catalog).
    "appendBatchRows.rows.subjectType" => @subject_types,
    "setBatchColumnMapping.defaultSubjectType" => @subject_types
  }

  @doc "Every sanction route by name."
  @spec routes() :: %{String.t() => map()}
  def routes, do: @routes

  @doc "One route of `routes/0`."
  @spec route(String.t()) :: map()
  def route(name), do: Map.fetch!(@routes, name)

  @doc "Fields of the nested lists by `\"route.field\"`, checked element by element."
  @spec nested_fields() :: %{String.t() => map()}
  def nested_fields, do: @nested

  @doc "Value sets by `\"route.field\"`, checked before sending (a list field: every element)."
  @spec value_sets() :: %{String.t() => [String.t()]}
  def value_sets, do: @value_sets

  @doc "Risk domains a screening can be narrowed to (`riskDomains`); omitted: every domain."
  @spec risk_domains() :: [String.t()]
  def risk_domains, do: @risk_domains

  @doc "Name-screening presets; sent with `riskDomains`, their intersection is screened."
  @spec screen_modes() :: [String.t()]
  def screen_modes, do: @screen_modes

  @doc "Wallet-screening depth; the wider modes add exposure and crypto-intelligence hits."
  @spec wallet_screen_modes() :: [String.t()]
  def wallet_screen_modes, do: @wallet_screen_modes

  @doc "`person`, `organization`."
  @spec subject_types() :: [String.t()]
  def subject_types, do: @subject_types

  @doc """
  How much of the requested scope a screening covered: `COMPLETE` (every
  requested domain), `PARTIAL` (some domain has no list; see
  `uncoveredRiskDomains`, `uncoveredSources`), `DEGRADED` (the candidate
  search was limited; screen again).
  """
  @spec coverage_statuses() :: [String.t()]
  def coverage_statuses, do: ~w(COMPLETE PARTIAL DEGRADED)

  @doc "`exact`, `probable`, `possible`."
  @spec hit_types() :: [String.t()]
  def hit_types, do: ~w(exact probable possible)

  @doc """
  Why a screening's coverage is not `COMPLETE` (`coverageReasons`).
  `JURISDICTION_LISTS_UNAVAILABLE` is informational: the country risk lists
  could not be read, so the country was not assessed; the name result and
  `coverageStatus` are unchanged.
  """
  @spec coverage_reasons() :: [String.t()]
  def coverage_reasons,
    do:
      ~w(NO_APPLICABLE_DOMAIN DOMAIN_NOT_PUBLISHED DATASET_NOT_PUBLISHED JURISDICTION_LISTS_UNAVAILABLE)

  @doc """
  Country risk lists of name screening (`jurisdictionRisk`). The subject's
  countries (`country`, `nationality`, `residenceCountry`,
  `registrationCountry`) are compared with each list one by one.
  `FATF_CALL_FOR_ACTION` (effect `REVIEW`) turns an allow into a review;
  `FATF_INCREASED_MONITORING` and `EU_HIGH_RISK_THIRD_COUNTRIES` (EU Delegated
  Regulation 2016/1675) are information only (`INFO`). A country never blocks
  on its own.
  """
  @spec jurisdiction_list_codes() :: [String.t()]
  def jurisdiction_list_codes,
    do: ~w(FATF_CALL_FOR_ACTION FATF_INCREASED_MONITORING EU_HIGH_RISK_THIRD_COUNTRIES)

  @doc "Effect of a country risk match: `REVIEW`, `INFO`; `jurisdictionRisk.effect` is `NONE` without a match."
  @spec jurisdiction_risk_effects() :: [String.t()]
  def jurisdiction_risk_effects, do: ~w(REVIEW INFO NONE)

  @doc "`jurisdictionRisk.status`: `ASSESSED`, `NO_COUNTRY` (none given), `UNAVAILABLE` (lists not read)."
  @spec jurisdiction_risk_statuses() :: [String.t()]
  def jurisdiction_risk_statuses, do: ~w(ASSESSED NO_COUNTRY UNAVAILABLE)

  @doc """
  Why a website hit matched (`hits[].matchType`): the listed host itself
  (`EXACT_HOST`, score 100) or a subdomain of it (`PARENT_DOMAIN`, score 80).
  """
  @spec website_match_types() :: [String.t()]
  def website_match_types, do: ~w(EXACT_HOST PARENT_DOMAIN)

  @doc """
  Bulk screening job states: `DRAFT → UPLOADED → VALIDATING → VALIDATED →
  QUEUED → RUNNING → REPORTING → COMPLETED`, or `FAILED` (`failureCode`),
  `CANCELLED`, `ERASED`.
  """
  @spec batch_statuses() :: [String.t()]
  def batch_statuses,
    do:
      ~w(DRAFT UPLOADED VALIDATING VALIDATED QUEUED RUNNING REPORTING COMPLETED FAILED CANCELLED ERASED)

  @doc "Bulk screening report formats; `pdf` takes the language from `lang`, then Turkish."
  @spec batch_report_formats() :: [String.t()]
  def batch_report_formats, do: ~w(pdf pdf_tr pdf_en xlsx csv)

  @doc "Bulk screening row and hit decisions: `block`, `review`, `allow`."
  @spec batch_decisions() :: [String.t()]
  def batch_decisions, do: ~w(block review allow)

  @doc """
  Whether a screening answer (the `data` a screening function returned)
  can be read as "nothing found".

  True only when it has no match or hit of any kind (`matches`, `hits`,
  `publicationHits`), no `isSanctioned`, `isBlacklisted`, `matched` or
  `caseRequired` flag, no blocking `decision` and, when it reports
  coverage, `coverageStatus` is `COMPLETE`. A `PARTIAL` or `DEGRADED`
  screening and a replay without coverage (`nil`) are never clear. Account
  and adverse-media screening report no coverage; their hits and flags
  decide. A failed screening never reaches this function: it is an error.
  """
  @spec clear_screening?(term()) :: boolean()
  def clear_screening?(result) when is_map(result) do
    decision = if is_binary(result["decision"]), do: String.downcase(result["decision"]), else: ""

    cond do
      Enum.any?(~w(matches hits publicationHits), &match?([_ | _], result[&1])) ->
        false

      Enum.any?(~w(isSanctioned isBlacklisted matched caseRequired), &(result[&1] == true)) ->
        false

      decision in ~w(block blocked reject rejected review hit escalate) ->
        false

      Map.has_key?(result, "coverageStatus") ->
        result["coverageStatus"] == "COMPLETE"

      true ->
        true
    end
  end

  def clear_screening?(_), do: false
end
