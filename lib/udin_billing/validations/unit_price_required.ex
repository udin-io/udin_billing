defmodule UdinBilling.Validations.UnitPriceRequired do
  @moduledoc """
  When the app prices one unit per place (`UdinBilling.Config.unit_prices?/0`), a bundle
  can only be sold at a place that has a unit price (`UdinBilling.UnitPrices`): a
  bundle's full price and saving are worked out from it, and a place a single unit can't
  be bought at shouldn't sell bundles either.

  Checked for listed paid plans when they're created or their scopes change, so a bundle
  already on sale can still be renamed or taken off sale after its place's price is
  removed. Unit plans themselves are unlisted and never checked.

  A catalog import (`UdinBilling.Catalog`) applies this rule itself, to the file as a
  whole: a file may list a bundle before its place's price. It passes `skip/0` as the
  action's context.
  """
  use Ash.Resource.Validation

  @doc "The action context that skips this validation."
  @spec skip() :: map()
  def skip, do: %{unit_price_required: :skip}

  @impl true
  def validate(%{context: %{unit_price_required: :skip}}, _opts, _context), do: :ok

  def validate(changeset, _opts, _context) do
    scopes = Ash.Changeset.get_attribute(changeset, :scopes) || []

    cond do
      not UdinBilling.Config.unit_prices?() -> :ok
      not checked?(changeset) -> :ok
      Ash.Changeset.get_attribute(changeset, :listed) == false -> :ok
      Ash.Changeset.get_attribute(changeset, :kind) == :free -> :ok
      scopes == [] -> :ok
      UdinBilling.UnitPrices.priced?(scopes) -> :ok
      true -> {:error, field: :scopes, message: "set the unit price of this place first"}
    end
  end

  defp checked?(%{action_type: :create}), do: true
  defp checked?(changeset), do: Ash.Changeset.changing_attribute?(changeset, :scopes)
end
