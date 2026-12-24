defmodule UdinBilling.ScopeUseTest do
  @moduledoc """
  What still ties buyers or the shop to a place, asked before an app deletes it
  (e.g. one direction of a line).
  """
  use UdinBilling.DataCase, async: true

  alias UdinBilling.{Purchases, ScopeUse}

  @north ["north", "north-back"]

  # A bundle bought and then taken off sale, so only the buyer's units can keep the place.
  defp bought(attrs \\ %{}, opts \\ []) do
    user = user_fixture()
    plan = plan_fixture(Map.merge(%{scopes: @north, features: %{"rides" => 2}}, attrs))
    purchase = paid_purchase_fixture(user, plan, opts)
    off_sale(plan)
    %{user: user, plan: plan, purchase: purchase}
  end

  defp off_sale(plan), do: Ash.update!(plan, %{}, action: :deactivate, authorize?: false)

  defp use_rides(user, count) do
    for n <- 1..count do
      {:ok, _} = UdinBilling.consume(user.id, "rides", reference: "b#{n}", scope: "north")
    end
  end

  test "a place nothing was ever sold at is free" do
    assert is_nil(ScopeUse.find(["north"], "rides"))
    assert is_nil(ScopeUse.find([], "rides"))
  end

  test "a plan on sale there, listed or hidden, keeps it" do
    for listed <- [true, false] do
      plan = plan_fixture(%{scopes: @north, listed: listed})

      assert ScopeUse.find(["north-back"], "rides") == :on_sale
      assert is_nil(ScopeUse.find(["south"], "rides"))

      off_sale(plan)
      assert is_nil(ScopeUse.find(["north-back"], "rides"))
    end
  end

  test "a plan usable anywhere keeps no place" do
    paid_purchase_fixture(user_fixture(), plan_fixture())

    assert is_nil(ScopeUse.find(["north"], "rides"))
  end

  test "units bought and not used keep it, until the last one is used" do
    %{user: user} = bought()
    assert ScopeUse.find(["north"], "rides") == :unused_units

    use_rides(user, 1)
    assert ScopeUse.find(["north"], "rides") == :unused_units

    use_rides(user, 2)
    assert is_nil(ScopeUse.find(["north"], "rides"))
  end

  test "one buyer who used everything doesn't hide another who didn't" do
    %{user: done} = bought()
    use_rides(done, 2)
    bought()

    assert ScopeUse.find(["north"], "rides") == :unused_units
  end

  test "a unit held for work in progress still counts, it may come back" do
    %{user: user} = bought(%{features: %{"rides" => 1}})
    {:ok, _} = UdinBilling.reserve(user.id, "rides", reference: "held", scope: "north")

    assert ScopeUse.find(["north"], "rides") == :unused_units
  end

  test "unlimited units keep it until they expire" do
    %{user: user} = bought(%{features: %{"rides" => :unlimited}})
    use_rides(user, 1)

    assert ScopeUse.find(["north"], "rides") == :unused_units
  end

  test "expired and refunded units don't keep it" do
    bought(%{}, paid_at: DateTime.add(DateTime.utc_now(), -30, :day))
    assert is_nil(ScopeUse.find(["north"], "rides"))

    %{purchase: purchase} = bought()
    {:ok, _} = UdinBilling.refund(purchase.id, "asked")
    assert is_nil(ScopeUse.find(["north"], "rides"))
  end

  test "an active subscription keeps it" do
    plan = subscription_plan_fixture(%{scopes: @north, features: %{"rides" => 2}})
    now = DateTime.utc_now()

    {:ok, _} =
      UdinBilling.apply_customer("fake", user_fixture().id, %{
        subscriptions: [sub_state(%{period_starts_at: DateTime.add(now, -1, :day)})],
        purchases: []
      })

    off_sale(plan)

    assert ScopeUse.find(["north"], "rides") == :unused_units
    assert is_nil(ScopeUse.find(["south"], "rides"))
  end

  test "a checkout still open keeps it, the buyer may be paying now" do
    plan = plan_fixture(%{scopes: @north})
    {:ok, _} = Purchases.start(user_fixture().id, plan.id, "fake")
    off_sale(plan)

    assert ScopeUse.find(["north"], "rides") == :unused_units
  end

  test "is UdinBilling.scope_use/2" do
    plan_fixture(%{scopes: @north})

    assert UdinBilling.scope_use(["north"], "rides") == :on_sale
  end
end
