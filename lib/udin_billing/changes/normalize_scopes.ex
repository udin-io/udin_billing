defmodule UdinBilling.Changes.NormalizeScopes do
  @moduledoc """
  Saves a plan's scopes sorted and without repeats (`UdinBilling.Plan.normalize_scopes/1`).

  ## Why
  A place is identified by its scopes as a whole: the unit price of a line, the bundles
  counted on it, the dashboard's choice. Two directions sent as `[b, a]` once and `[a, b]`
  another time must be the same place, so the order an app happens to send never matters.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.fetch_change(changeset, :scopes) do
      {:ok, scopes} ->
        Ash.Changeset.force_change_attribute(
          changeset,
          :scopes,
          UdinBilling.Plan.normalize_scopes(scopes)
        )

      :error ->
        changeset
    end
  end
end
