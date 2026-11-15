defmodule Lunixi.Reference do
  @moduledoc """
  Lunixi address dictionary for Türkiye (province → district → neighborhood).
  The codes fill an `ADDRESS` input field, e.g. a debtor address:
  `%{"provinceCode" => "06", "districtCode" => ..., "neighborhoodCode" => ..., "line" => ...}`.

  The answer is the gateway envelope with `data.items: [%{"code" => ..., "name" => ...}]`.
  An empty list means the data for that level is not published yet; show that
  state instead of inventing codes.
  """
  alias Lunixi.{Client, Error}

  @base "/api/v1/reference/tr-address"
  @province_code ~r/\A(0[1-9]|[1-7][0-9]|8[01])\z/
  @district_code ~r/\A[0-9]{1,12}\z/

  @doc "Provinces with their code (`01`–`81`)."
  def list_provinces(client), do: Client.request(client, :get, @base <> "/provinces")

  @doc "Districts of a province (`province_code` `01`–`81`); otherwise code `PROVINCE_CODE`."
  def list_districts(client, province_code) do
    if is_binary(province_code) and Regex.match?(@province_code, province_code),
      do:
        Client.request(client, :get, @base <> "/districts",
          query: [{"provinceCode", province_code}]
        ),
      else: Error.invalid("PROVINCE_CODE")
  end

  @doc "Neighborhoods of a district (digits, from `list_districts/2`); otherwise code `DISTRICT_CODE`."
  def list_neighborhoods(client, district_code) do
    if is_binary(district_code) and Regex.match?(@district_code, district_code),
      do:
        Client.request(client, :get, @base <> "/neighborhoods",
          query: [{"districtCode", district_code}]
        ),
      else: Error.invalid("DISTRICT_CODE")
  end
end
