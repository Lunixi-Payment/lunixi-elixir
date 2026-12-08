defmodule Lunixi.Fraud.DecisionWarningValues do
  @moduledoc """
  `warnings` of a fraud decision (`Lunixi.Fraud.evaluate/2`, `data["warnings"]`).

  Each warning (`%{"code" => "field_missing", "field" => ..., "affects" => ...}`)
  names a request field that was missing and the check family that is weaker
  without it. Warnings are informational: they never change the decision. New
  codes and families may be added; ignore unknown ones. Same lists as the Node
  SDK `fraud/decision-warning-values.js`.
  """

  @codes ~w(field_missing)
  @affects ~w(customer_history amount_rules outcome_labels device_signals network_signals card_signals payee_history)

  @doc "`code` of a decision warning."
  def codes, do: @codes
  @doc "`affects` of a decision warning: the check family weaker without the field."
  def affects, do: @affects
end
