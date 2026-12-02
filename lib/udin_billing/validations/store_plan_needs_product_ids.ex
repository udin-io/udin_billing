defmodule UdinBilling.Validations.StorePlanNeedsProductIds do
  @moduledoc """
  A plan sold through the app stores must list the ids the stores know it by
  (`provider_product_ids`): without them no store purchase can ever match it.
  """
  use Ash.Resource.Validation

  @impl true
  def validate(changeset, _opts, _context) do
    sold_through = Ash.Changeset.get_attribute(changeset, :sold_through)
    ids = Ash.Changeset.get_attribute(changeset, :provider_product_ids) || %{}

    if sold_through == :stores and not any_id?(ids) do
      {:error,
       field: :provider_product_ids,
       message: "plans sold through the app stores need the ids the stores know them by"}
    else
      :ok
    end
  end

  defp any_id?(ids), do: Enum.any?(ids, fn {_provider, value} -> List.wrap(value) != [] end)
end
