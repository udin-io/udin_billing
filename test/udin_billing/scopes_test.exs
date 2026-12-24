defmodule UdinBilling.ScopesTest do
  use UdinBilling.DataCase, async: false

  alias UdinBilling.{Quotas, Sources}

  @t0 ~U[2026-11-01 10:00:00.000000Z]
  @dokki ["route-a", "route-a-return"]
  @maadi ["route-b"]

  setup do
    %{user: user_fixture()}
  end

  defp at(minutes), do: DateTime.add(@t0, minutes, :minute)

  defp left(user, opts) do
    {:ok, balance} = Quotas.balance(user.id, "rides", Keyword.put_new(opts, :now, at(5)))
    balance.remaining
  end

  defp bundle(user, rides, scopes, days \\ 30) do
    plan =
      plan_fixture(%{
        validity_unit: :day,
        validity_count: days,
        scopes: scopes,
        features: %{"rides" => rides}
      })

    paid_purchase_fixture(user, plan, paid_at: @t0)
  end

  describe "a scoped plan" do
    test "keeps its scopes and its purchase copies them" do
      plan = plan_fixture(%{scopes: @dokki, features: %{"rides" => 5}})
      purchase = paid_purchase_fixture(user_fixture(), plan, paid_at: @t0)

      assert plan.scopes == @dokki
      assert purchase.scopes == @dokki
    end

    test "a checkout keeps the scopes it started with", %{user: user} do
      plan = plan_fixture(%{scopes: @dokki, features: %{"rides" => 5}})
      {:ok, pending} = UdinBilling.Purchases.start(user.id, plan.id, "fake")

      Ash.update!(plan, %{scopes: @maadi}, authorize?: false)

      {:ok, paid} =
        UdinBilling.Purchases.confirm_payment(pending.id, %{
          amount: plan.price,
          currency: plan.currency
        })

      assert paid.scopes == @dokki
    end

    test "a sold plan's scopes can't change: a new version is needed", %{user: user} do
      purchase = bundle(user, 5, @dokki)
      plan = Ash.get!(Plan, purchase.plan_id, authorize?: false)

      assert {:error, error} = Ash.update(plan, %{scopes: @maadi}, authorize?: false)
      assert Exception.message(error) =~ "create a new version"
    end

    test "a plan without scopes has none" do
      assert plan_fixture(%{features: %{"rides" => 5}}).scopes == []
    end

    test "the purchase's source carries the scopes", %{user: user} do
      bundle(user, 5, @dokki)

      assert [%Sources.Source{scopes: @dokki}] =
               user.id |> Sources.list(at(1)) |> Enum.filter(&(&1.kind == :purchase))
    end
  end

  describe "spending with a scope" do
    test "spends only credits valid for that scope", %{user: user} do
      bundle(user, 5, @dokki)

      assert {:error, :insufficient_quota} =
               Quotas.consume(user.id, "rides", reference: "b1", scope: "route-b", now: at(1))

      assert {:ok, [usage]} =
               Quotas.consume(user.id, "rides",
                 reference: "b2",
                 scope: "route-a-return",
                 now: at(1)
               )

      assert Ash.get!(Grant, usage.grant_id, authorize?: false).scopes == @dokki
    end

    test "a spend without a scope never takes scoped credits", %{user: user} do
      bundle(user, 5, @dokki)

      assert {:error, :insufficient_quota} =
               Quotas.consume(user.id, "rides", reference: "b1", now: at(1))
    end

    test "unscoped credits are spendable with or without a scope", %{user: user} do
      bundle(user, 1, [])
      bundle(user, 1, [])

      assert {:ok, _} = Quotas.consume(user.id, "rides", reference: "b1", now: at(1))

      assert {:ok, _} =
               Quotas.consume(user.id, "rides", reference: "b2", scope: "route-a", now: at(1))
    end

    test "takes the soonest-expiring valid credits first, skipping other scopes", %{user: user} do
      bundle(user, 5, @maadi, 1)
      long = bundle(user, 5, @dokki, 30)
      short = bundle(user, 5, @dokki, 7)

      {:ok, [usage]} =
        Quotas.consume(user.id, "rides", reference: "b1", scope: "route-a", now: at(1))

      assert Ash.get!(Grant, usage.grant_id, authorize?: false).purchase_id == short.id
      refute usage.grant_id == long.id
    end

    test "a hold and its commit keep to the scope", %{user: user} do
      bundle(user, 1, @dokki)

      assert {:ok, _} =
               Quotas.reserve(user.id, "rides", reference: "r1", scope: "route-a", now: at(1))

      assert {:ok, [committed]} =
               Quotas.commit(user.id, "rides", reference: "r1", scope: "route-a", now: at(2))

      assert committed.status == :committed
      assert left(user, scope: "route-a") == 0
    end
  end

  describe "balance/3" do
    test "with a scope, counts the credits that scope can spend", %{user: user} do
      bundle(user, 5, @dokki)
      bundle(user, 3, @maadi)
      bundle(user, 2, [])

      assert left(user, scope: "route-a") == 7
      assert left(user, scope: "route-b") == 5
      assert left(user, scope: "route-c") == 2
    end

    test "without a scope, counts only unscoped credits, as a spend would", %{user: user} do
      bundle(user, 5, @dokki)
      bundle(user, 2, [])

      assert left(user, []) == 2
    end

    test "counts a bought bundle before its first spend", %{user: user} do
      bundle(user, 4, @dokki)

      assert left(user, scope: "route-a") == 4
    end
  end

  describe "UdinBilling.access/2" do
    test "counts every credit the user owns, scoped ones included", %{user: user} do
      bundle(user, 5, @dokki)
      bundle(user, 2, [])

      assert UdinBilling.access(user.id, now: at(5)).counters["rides"].remaining == 7
    end
  end

  describe "by_source/3" do
    test "lists each bundle's credits with its scopes and expiry, soonest first", %{user: user} do
      long = bundle(user, 10, @dokki, 30)
      short = bundle(user, 5, @dokki, 7)
      {:ok, _} = Quotas.consume(user.id, "rides", reference: "b1", scope: "route-a", now: at(1))

      assert [first, second] = Quotas.by_source(user.id, "rides", now: at(5))

      assert %{purchase_id: id, remaining: 4, amount: 5, scopes: @dokki} = first
      assert id == short.id
      assert %{purchase_id: long_id, remaining: 10, amount: 10} = second
      assert long_id == long.id
      assert DateTime.compare(first.expires_at, second.expires_at) == :lt
    end

    test "with a scope, lists only the bundles valid for it", %{user: user} do
      bundle(user, 5, @dokki)
      maadi = bundle(user, 3, @maadi)

      assert [%{purchase_id: id}] =
               Quotas.by_source(user.id, "rides", scope: "route-b", now: at(5))

      assert id == maadi.id
    end

    test "leaves out a used-up bundle", %{user: user} do
      bundle(user, 1, @dokki)
      {:ok, _} = Quotas.consume(user.id, "rides", reference: "b1", scope: "route-a", now: at(1))

      assert Quotas.by_source(user.id, "rides", now: at(5)) == []
    end

    test "leaves out an expired bundle", %{user: user} do
      bundle(user, 5, @dokki, 1)

      assert Quotas.by_source(user.id, "rides", now: DateTime.add(@t0, 2, :day)) == []
    end
  end

  describe "Config.scope_options/0" do
    test "is empty without the app's hook" do
      assert UdinBilling.Config.scope_options() == []
    end

    test "returns the app's places" do
      with_env(:scope_options, {UdinBilling.Test.ScopeOptions, :places}, fn ->
        assert [%{label: "North line"}, %{label: "South line"}] =
                 UdinBilling.Config.scope_options()
      end)
    end

    test "a hook that answers something else fails loudly" do
      with_env(:scope_options, {UdinBilling.Test.ScopeOptions, :broken}, fn ->
        assert_raise ArgumentError, ~r/scope_options/, fn ->
          UdinBilling.Config.scope_options()
        end
      end)
    end
  end

  describe "UdinBilling.by_source/3" do
    test "is the same list as Quotas.by_source/3", %{user: user} do
      bundle(user, 5, @dokki)

      assert UdinBilling.by_source(user.id, "rides", now: at(5)) ==
               Quotas.by_source(user.id, "rides", now: at(5))
    end
  end

  describe "order and repeats" do
    test "a plan keeps its scopes sorted, without repeats" do
      plan = plan_fixture(%{scopes: ["route-b", "route-a", "route-b"], features: %{"rides" => 5}})

      assert plan.scopes == ["route-a", "route-b"]
    end

    test "the app's places come back sorted too" do
      with_env(:scope_options, {UdinBilling.Test.ScopeOptions, :reversed}, fn ->
        assert [%{scopes: ["north", "north-back"]}] = UdinBilling.Config.scope_options()
      end)
    end
  end
end
