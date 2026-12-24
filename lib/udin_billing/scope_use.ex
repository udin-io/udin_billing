defmodule UdinBilling.ScopeUse do
  @moduledoc """
  What still ties the shop or its buyers to some scopes.

  ## Why
  A plan's scopes are ids of the app's own records (e.g. the routes of a line). The
  library can't stop the app from deleting one, and a buyer whose units only work there
  would lose them. An app asks `find/2` before it deletes such a record.

  ## How it works
  `:on_sale` when any plan on sale, listed or hidden, can be used at one of the scopes.
  Otherwise `:unused_units` when a buyer could still spend there. A purchase counts until
  its access ends, unless its units are all used: its only lot has nothing left and no hold
  that could give a unit back. Two cases count to be safe:

    * a purchase whose units come in cycles, since a later cycle brings more,
    * a checkout still open, since the buyer may be paying right now. It stops counting once
      it's paid, or cancelled as abandoned (`UdinBilling.Purchases.cancel_stale/2`).

  Plans and purchases without scopes work anywhere, so they never tie one place.
  """
  require Ash.Query

  alias UdinBilling.{Config, Grant, Plan, Purchase, Subscription, Usage}

  @type use :: :on_sale | :unused_units

  @doc """
  Why `scopes` are still in use, or nil when they aren't. `key` is the counter whose units
  are spent there (e.g. `"rides"`). Reads only, no actor.
  """
  @spec find([String.t()], String.t()) :: use() | nil
  def find(scopes, key) when is_list(scopes) and is_binary(key) do
    cond do
      scopes == [] -> nil
      on_sale?(scopes) -> :on_sale
      open_checkout?(scopes) or unused_units?(scopes, key) or subscribed?(scopes) -> :unused_units
      true -> nil
    end
  end

  defp on_sale?(scopes) do
    Plan
    |> Ash.Query.filter(status == :active and fragment("? && ?", scopes, ^scopes))
    |> Ash.exists?(authorize?: false)
  end

  defp open_checkout?(scopes) do
    Purchase
    |> Ash.Query.filter(status in [:pending, :failed] and fragment("? && ?", scopes, ^scopes))
    |> Ash.exists?(authorize?: false)
  end

  defp unused_units?(scopes, key) do
    {one_off, in_cycles} =
      scopes
      |> live_purchases()
      |> Enum.split_with(&is_nil(&1.cycle_unit))

    in_cycles != [] or not all_used?(Enum.map(one_off, & &1.id), key)
  end

  defp live_purchases(scopes) do
    now = DateTime.utc_now()

    Purchase
    |> Ash.Query.filter(
      status == :paid and fragment("? && ?", scopes, ^scopes) and
        (is_nil(access_expires_at) or access_expires_at > ^now)
    )
    |> Ash.Query.select([:id, :cycle_unit])
    |> Ash.read!(authorize?: false)
  end

  # A lot is only made at the first spend, so a purchase without one is still untouched.
  defp all_used?([], _key), do: true

  defp all_used?(purchase_ids, key) do
    empty =
      Grant
      |> Ash.Query.filter(purchase_id in ^purchase_ids and feature_key == ^key and remaining == 0)
      |> Ash.count!(authorize?: false)

    empty == length(purchase_ids) and not held?(purchase_ids, key)
  end

  defp held?(purchase_ids, key) do
    Usage
    |> Ash.Query.filter(
      status == :held and grant.purchase_id in ^purchase_ids and grant.feature_key == ^key
    )
    |> Ash.exists?(authorize?: false)
  end

  # Each renewal brings new units, so an active subscription always counts.
  defp subscribed?(scopes) do
    Subscription
    |> Ash.Query.for_read(:active, %{
      user_ids: nil,
      at: DateTime.utc_now(),
      include_grace: Config.grace_access?()
    })
    |> Ash.Query.filter(fragment("? && ?", scopes, ^scopes))
    |> Ash.exists?(authorize?: false)
  end
end
