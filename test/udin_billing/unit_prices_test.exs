defmodule UdinBilling.UnitPricesTest do
  @moduledoc """
  The price of one unit at each place (e.g. one ride on a line), kept as a hidden
  plan of one unit per place, so it's bought through the same checkout as any bundle.
  """
  use UdinBilling.DataCase, async: false

  alias UdinBilling.UnitPrices

  @north ["north", "north-back"]

  defp admin, do: %{admin: true}

  setup do
    enable_unit_prices()
  end

  defp set!(scopes, price) do
    {:ok, plan} = UnitPrices.set(scopes, price, admin())
    plan
  end

  describe "set/3" do
    test "creates a hidden plan of one unit for the place" do
      plan = set!(@north, Decimal.new("150"))

      assert plan.scopes == @north
      refute plan.listed
      assert plan.kind == :one_time
      assert plan.features == %{"rides" => 1}
      assert Decimal.equal?(plan.price, 150)
      assert plan.name == %{"en" => "Single ride North line", "ar" => "رحلة واحدة North line"}
      refute plan.id in Enum.map(UdinBilling.plans_for_sale(), & &1.id)
    end

    test "the same price again changes nothing" do
      first = set!(@north, Decimal.new("150"))

      assert set!(@north, Decimal.new("150.00")).id == first.id
    end

    test "a new price on an unsold plan updates it in place" do
      first = set!(@north, Decimal.new("150"))
      second = set!(@north, Decimal.new("175"))

      assert second.id == first.id
      assert Decimal.equal?(second.price, 175)
    end

    test "a new price on a sold plan makes a new version and takes the old one off sale" do
      first = set!(@north, Decimal.new("150"))
      paid_purchase_fixture(user_fixture(), first)

      second = set!(@north, Decimal.new("175"))

      assert second.id != first.id
      assert Decimal.equal?(second.price, 175)
      assert Ash.get!(Plan, first.id, authorize?: false).status == :inactive
      assert UnitPrices.current("north").id == second.id
    end

    test "no price takes the place's unit off sale" do
      first = set!(@north, Decimal.new("150"))

      assert {:ok, nil} = UnitPrices.set(@north, nil, admin())
      assert Ash.get!(Plan, first.id, authorize?: false).status == :inactive
      assert is_nil(UnitPrices.current("north"))
    end

    test "a removed price can be set again, any number of times" do
      for price <- ["150", "150", "175"] do
        plan = set!(@north, Decimal.new(price))
        assert UnitPrices.current("north").id == plan.id
        assert Decimal.equal?(plan.price, price)
        assert {:ok, nil} = UnitPrices.set(@north, nil, admin())
      end
    end

    test "a sold price can change more than once" do
      for price <- ["150", "175", "200"] do
        plan = set!(@north, Decimal.new(price))
        paid_purchase_fixture(user_fixture(), plan)
        assert Decimal.equal?(UnitPrices.current("north").price, price)
      end
    end

    test "a price of zero or less is refused" do
      assert {:error, _} = UnitPrices.set(@north, Decimal.new("0"), admin())
      assert is_nil(UnitPrices.current("north"))
    end

    test "only admins can set prices" do
      assert {:error, :forbidden} = UnitPrices.set(@north, Decimal.new("150"), %{admin: false})
    end
  end

  describe "current/1" do
    test "finds the place's unit by any of its scopes" do
      plan = set!(@north, Decimal.new("150"))

      assert UnitPrices.current("north").id == plan.id
      assert UnitPrices.current("north-back").id == plan.id
      assert is_nil(UnitPrices.current("south"))
    end

    test "a bundle with the same scopes is never taken for the unit" do
      unit = set!(@north, Decimal.new("150"))
      plan_fixture(%{scopes: @north, features: %{"rides" => 10}})

      assert UnitPrices.current("north").id == unit.id
    end
  end

  describe "list/1" do
    test "every place the app offers, with its price or none" do
      set!(@north, Decimal.new("150"))

      assert {:ok, [north, south]} = UnitPrices.list(admin())
      assert north.label == "North line" and Decimal.equal?(north.price, 150)
      assert south.label == "South line" and is_nil(south.price)
    end

    test "counts each place's bundles on sale" do
      set!(@north, Decimal.new("150"))
      plan_fixture(%{scopes: @north, features: %{"rides" => 10}})
      plan_fixture(%{scopes: @north, features: %{"rides" => 20}})
      off = plan_fixture(%{scopes: @north, features: %{"rides" => 5}})
      Ash.update!(off, %{status: :inactive}, authorize?: false)

      assert {:ok, [north, south]} = UnitPrices.list(admin())
      assert north.bundles == 2
      assert south.bundles == 0
    end

    test "only admins can list them" do
      assert {:error, :forbidden} = UnitPrices.list(%{admin: false})
    end
  end

  describe "UdinBilling.unit_plan/1" do
    test "is current/1" do
      plan = set!(@north, Decimal.new("150"))

      assert UdinBilling.unit_plan("north").id == plan.id
    end
  end

  describe "bundles need the place's unit price" do
    test "a listed bundle for a place without a unit price is refused" do
      assert {:error, error} =
               Ash.create(
                 Plan,
                 %{
                   code: "north-pack",
                   name: %{"en" => "North pack", "ar" => "باقة"},
                   kind: :one_time,
                   price: Decimal.new("1050"),
                   scopes: @north,
                   features: %{"rides" => 10}
                 },
                 authorize?: false
               )

      assert Exception.message(error) =~ "set the unit price of this place first"
    end

    test "once the place has a unit price, the bundle is saved" do
      set!(@north, Decimal.new("150"))

      assert %Plan{} = plan_fixture(%{scopes: @north, features: %{"rides" => 10}})
    end

    test "moving a bundle to a place without a unit price is refused" do
      set!(@north, Decimal.new("150"))
      plan = plan_fixture(%{scopes: @north, features: %{"rides" => 10}})

      assert {:error, _} = Ash.update(plan, %{scopes: ["south"]}, authorize?: false)
    end

    test "an existing bundle can still be renamed after its place's price is removed" do
      set!(@north, Decimal.new("150"))
      plan = plan_fixture(%{scopes: @north, features: %{"rides" => 10}})
      {:ok, nil} = UnitPrices.set(@north, nil, admin())

      assert {:ok, _} =
               Ash.update(plan, %{name: %{"en" => "New", "ar" => "جديد"}}, authorize?: false)
    end

    test "without unit prices configured, nothing is required" do
      put_env(:unit_counter, nil)

      assert %Plan{} = plan_fixture(%{scopes: ["south"], features: %{"rides" => 10}})
    end
  end

  describe "the order of a place's ids never matters" do
    test "the same place in another order is the same unit" do
      first = set!(["north-back", "north"], Decimal.new("150"))

      assert set!(@north, Decimal.new("150")).id == first.id
      assert UnitPrices.priced?(["north-back", "north"])
      assert {:ok, [%{price: price} | _]} = UnitPrices.list(admin())
      assert Decimal.equal?(price, 150)
    end

    test "a bundle saved with its ids in another order counts for the place" do
      set!(@north, Decimal.new("150"))
      plan_fixture(%{scopes: ["north-back", "north"], features: %{"rides" => 10}})

      assert {:ok, [%{bundles: 1} | _]} = UnitPrices.list(admin())
    end
  end
end
