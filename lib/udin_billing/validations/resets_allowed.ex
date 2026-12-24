defmodule UdinBilling.Validations.ResetsAllowed do
  @moduledoc """
  With `config :udin_billing, plan_resets: false`, a plan's counters are given once and end
  with the plan, e.g. where a bundle is a number of rides until its expiry.

  Subscriptions are left out: they refill once per paid period
  (`UdinBilling.Changes.DefaultCycle`). Checked only when a reset is being set, so a plan
  saved before the setting was turned off can still be renamed or taken off sale.
  """
  use Ash.Resource.Validation

  @impl true
  def validate(changeset, _opts, _context) do
    cond do
      UdinBilling.Config.plan_resets?() -> :ok
      not Ash.Changeset.changing_attribute?(changeset, :cycle_unit) -> :ok
      Ash.Changeset.get_attribute(changeset, :cycle_unit) == nil -> :ok
      Ash.Changeset.get_attribute(changeset, :kind) == :recurring -> :ok
      true -> {:error, field: :cycle_unit, message: "counter resets are disabled in this app"}
    end
  end
end
