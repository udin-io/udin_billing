defmodule UdinBilling.Changes.StorePlanHasNoPrice do
  @moduledoc """
  Clears `price`, `currency` and `original_price` on a plan sold through the app stores.

  ## Why
  The App Store and Google Play charge their own price for each country, with its tax and
  offers, and the app shows that price. A price typed on the plan would never be charged and
  would only drift from what buyers pay, so a store plan keeps none. This also undoes the
  attribute defaults (`price` 0 and the default currency) that a new plan starts with.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :sold_through) do
      :stores ->
        Ash.Changeset.force_change_attributes(changeset, %{
          price: nil,
          currency: nil,
          original_price: nil
        })

      _direct ->
        changeset
    end
  end
end
