defmodule UdinBilling.StorePlansTest do
  @moduledoc """
  Plans sold only through the app stores (`sold_through: :stores`): the stores charge their
  own price per country, so these plans carry no price, and their purchases no amount.
  """
  use UdinBilling.DataCase, async: false

  alias UdinBilling.{Admin, Catalog, Plan, Purchases}

  require Ash.Query

  defp store_plan(attrs \\ %{}) do
    Map.merge(
      %{
        code: "store-#{System.unique_integer([:positive])}",
        name: %{"en" => "Pro", "ar" => "برو"},
        kind: :one_time,
        sold_through: :stores,
        provider_product_ids: %{"revenuecat" => ["extra_import_1"]},
        features: %{"rides" => 1}
      },
      attrs
    )
  end

  describe "plan rules" do
    test "a store plan is saved without a price, currency or sale price" do
      plan = Ash.create!(Plan, store_plan(), authorize?: false)

      assert plan.sold_through == :stores
      assert is_nil(plan.price) and is_nil(plan.currency) and is_nil(plan.original_price)
    end

    test "a price given to a store plan is not kept" do
      plan =
        Ash.create!(
          Plan,
          store_plan(%{
            price: Decimal.new(99),
            currency: "EGP",
            original_price: Decimal.new(150)
          }),
          authorize?: false
        )

      assert is_nil(plan.price) and is_nil(plan.currency) and is_nil(plan.original_price)
    end

    test "a store plan needs the ids the stores know it by" do
      assert {:error, error} =
               Ash.create(Plan, store_plan(%{provider_product_ids: %{}}), authorize?: false)

      assert Exception.message(error) =~ "store"
    end

    test "the free plan can't be sold through the stores" do
      assert {:error, _} =
               Ash.create(Plan, store_plan(%{kind: :free, is_default: true}), authorize?: false)
    end

    test "plans are sold directly by default, and then still need a price" do
      assert plan_fixture().sold_through == :direct

      assert {:error, _} =
               Ash.create(
                 Plan,
                 %{
                   code: "direct-#{System.unique_integer([:positive])}",
                   name: %{"en" => "Weekly"},
                   kind: :one_time,
                   price: nil,
                   features: %{"rides" => 1}
                 },
                 authorize?: false
               )
    end

    test "where a plan is sold can't change once it has buyers" do
      plan = plan_fixture()
      paid_purchase_fixture(user_fixture(), plan)

      assert {:error, error} =
               plan
               |> Ash.Changeset.for_update(:update, %{
                 sold_through: :stores,
                 provider_product_ids: %{"revenuecat" => ["weekly"]}
               })
               |> Ash.update(authorize?: false)

      assert Exception.message(error) =~ "sold_through"
    end
  end

  describe "purchases" do
    test "a store purchase records no amount" do
      plan = Ash.create!(Plan, store_plan(), authorize?: false)

      assert {:ok, purchase} =
               Purchases.record_paid(user_fixture().id, plan.id, "revenuecat", "GPA.1")

      assert is_nil(purchase.amount) and is_nil(purchase.currency)
    end

    test "a store plan can't be bought through a direct checkout" do
      plan = Ash.create!(Plan, store_plan(), authorize?: false)

      assert {:error, error} = Purchases.start(user_fixture().id, plan.id, "fake")
      assert Exception.message(error) =~ "stores"
    end

    test "the money reports leave store purchases out (the stores report them)" do
      admin = user_fixture(%{admin: true})
      rider = user_fixture()
      direct = plan_fixture(%{price: Decimal.new("100")})
      store = Ash.create!(Plan, store_plan(), authorize?: false)

      paid_purchase_fixture(rider, direct)
      {:ok, _} = Purchases.record_paid(rider.id, store.id, "revenuecat", "GPA.2")

      from = DateTime.add(DateTime.utc_now(), -3600)
      to = DateTime.add(DateTime.utc_now(), 3600)

      assert {:ok, [%{currency: "EGP", purchases: 1} = row]} = Admin.revenue(admin, from, to)
      assert Decimal.equal?(row.gross, 100)
      assert {:ok, [%{plan_id: plan_id}]} = Admin.sales_by_plan(admin, from, to)
      assert plan_id == direct.id
    end
  end

  test "an admin can gift a store plan: amount 0, no currency, left out of the money" do
    admin = user_fixture(%{admin: true})
    rider = user_fixture()
    plan = Ash.create!(Plan, store_plan(), authorize?: false)

    assert {:ok, gift} = Admin.grant_plan(rider.id, plan.id, "support", admin)
    assert Decimal.equal?(gift.amount, 0) and is_nil(gift.currency)

    from = DateTime.add(DateTime.utc_now(), -3600)
    to = DateTime.add(DateTime.utc_now(), 3600)
    assert {:ok, []} = Admin.revenue(admin, from, to)
  end

  describe "a store plan with buyers" do
    setup do
      plan = Ash.create!(Plan, store_plan(%{code: "pro-store"}), authorize?: false)
      {:ok, _} = Purchases.record_paid(user_fixture().id, plan.id, "revenuecat", "GPA.7")
      %{plan: plan}
    end

    test "can still be renamed", %{plan: plan} do
      assert {:ok, renamed} =
               plan
               |> Ash.Changeset.for_update(:update, %{name: %{"en" => "Pro+", "ar" => "برو+"}})
               |> Ash.update(authorize?: false)

      assert renamed.name["en"] == "Pro+"
      assert is_nil(renamed.price)
    end

    test "survives exporting and importing the catalog again" do
      json = Catalog.export() |> Catalog.encode()

      assert {:ok, catalog} = Catalog.decode(json)
      assert {:ok, _changes} = Catalog.apply_catalog(catalog)
    end

    test "a refund of its purchase works and stays out of the money", %{plan: plan} do
      admin = user_fixture(%{admin: true})

      purchase =
        UdinBilling.Purchase
        |> Ash.Query.filter(plan_id == ^plan.id)
        |> Ash.read_one!(authorize?: false)

      assert {:ok, refunded} = Purchases.refund(purchase.id, "revenuecat refund")
      assert refunded.status == :refunded

      from = DateTime.add(DateTime.utc_now(), -3600)
      to = DateTime.add(DateTime.utc_now(), 3600)
      assert {:ok, []} = Admin.revenue(admin, from, to)
    end
  end

  describe "catalog file" do
    test "a store plan travels without a price" do
      Ash.create!(Plan, store_plan(%{code: "extra-import-1"}), authorize?: false)

      exported =
        Catalog.export() |> Catalog.encode() |> Jason.decode!() |> Map.fetch!("plans")

      assert %{"sold_through" => "stores", "price" => nil, "currency" => nil} =
               Enum.find(exported, &(&1["code"] == "extra-import-1"))
    end

    test "a file's store plan is imported without a price, and older files mean direct" do
      json =
        Jason.encode!(%{
          "format" => Catalog.Decoder.format(),
          "version" => Catalog.Decoder.version(),
          "features" => [
            %{
              "key" => "rides",
              "kind" => "counter",
              "name" => %{"en" => "Rides", "ar" => "رحلات"}
            }
          ],
          "plans" => [
            %{
              "code" => "pro-store",
              "name" => %{"en" => "Pro", "ar" => "برو"},
              "kind" => "recurring",
              "sold_through" => "stores",
              "validity_unit" => "month",
              "validity_count" => 1,
              "provider_product_ids" => %{"revenuecat" => ["pro_monthly"]},
              "features" => %{"rides" => 30}
            },
            %{
              "code" => "weekly-direct",
              "name" => %{"en" => "Weekly", "ar" => "أسبوعي"},
              "kind" => "one_time",
              "price" => "150",
              "currency" => "EGP",
              "features" => %{"rides" => 10}
            }
          ]
        })

      assert {:ok, catalog} = Catalog.decode(json)
      assert {:ok, _changes} = Catalog.apply_catalog(catalog)

      store = Ash.read_one!(Ash.Query.filter(Plan, code == "pro-store"), authorize?: false)
      direct = Ash.read_one!(Ash.Query.filter(Plan, code == "weekly-direct"), authorize?: false)

      assert store.sold_through == :stores and is_nil(store.price)
      assert direct.sold_through == :direct and Decimal.equal?(direct.price, 150)
    end
  end
end
