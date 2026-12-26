defmodule UdinBilling.Web.UnitPricesLiveTest do
  use UdinBilling.ConnCase

  require Ash.Query

  alias UdinBilling.UnitPrices

  @north ["north", "north-back"]

  setup do
    enable_unit_prices()

    %{conn: admin_conn()}
  end

  defp price(scope) do
    case UnitPrices.current(scope) do
      nil -> nil
      plan -> plan.price
    end
  end

  describe "the unit prices page" do
    test "lists every place, with no price yet", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/admin/billing/unit-prices")

      assert html =~ "North line" and html =~ "South line"
      assert html =~ "Needs a price and a plan"
    end

    test "highlights each place missing a unit price or bundles, and counts them", %{conn: conn} do
      {:ok, _} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})

      {:ok, view, html} = live(conn, "/admin/billing/unit-prices")

      assert has_element?(view, "#unit-row-north-north-back .ub-missing", "Needs a plan")
      refute has_element?(view, "#unit-row-north-north-back .ub-money.is-missing")
      assert has_element?(view, "#unit-row-south .ub-missing", "Needs a price and a plan")
      assert has_element?(view, "#unit-row-south .ub-money.is-missing")
      assert html =~ "2 of 2 places need setting up"
    end

    test "a place with a price and bundles isn't highlighted", %{conn: conn} do
      {:ok, _} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})
      plan_fixture(%{scopes: @north, features: %{"rides" => 10}})

      {:ok, view, html} = live(conn, "/admin/billing/unit-prices")

      refute has_element?(view, "#unit-row-north-north-back .ub-missing")
      refute has_element?(view, "#unit-row-north-north-back .is-missing")
      assert has_element?(view, "#unit-row-north-north-back", "1")
      assert html =~ "1 of 2 places need setting up"
    end

    test "saving a price sells one unit there", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices")

      html =
        view
        |> form("#unit-price-north-north-back", unit: %{price: "150"})
        |> render_submit()

      assert html =~ "Saved"
      assert Decimal.equal?(price("north"), 150)
    end

    test "a changed price is saved, and an empty one is refused", %{conn: conn} do
      {:ok, _} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})
      {:ok, view, html} = live(conn, "/admin/billing/unit-prices")
      assert html =~ ~s(value="150")

      view |> form("#unit-price-north-north-back", unit: %{price: "175"}) |> render_submit()
      assert Decimal.equal?(price("north"), 175)

      html = view |> form("#unit-price-north-north-back", unit: %{price: " "}) |> render_submit()
      assert html =~ "Enter a price"
      assert Decimal.equal?(price("north"), 175)
    end

    test "Take off sale stops selling one unit there, and a new price sells it again", ctx do
      {:ok, _} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})
      bundle = plan_fixture(%{scopes: @north, features: %{"rides" => 10}})
      {:ok, view, _html} = live(ctx.conn, "/admin/billing/unit-prices")

      assert has_element?(view, "#unit-off-sale-north-north-back[data-confirm]")
      html = view |> element("#unit-off-sale-north-north-back") |> render_click()

      assert html =~ "off sale"
      assert is_nil(price("north"))
      assert Ash.get!(Plan, bundle.id, authorize?: false).status == :active
      assert has_element?(view, "#unit-row-north-north-back .ub-missing", "Needs a price")

      view |> form("#unit-price-north-north-back", unit: %{price: "150"}) |> render_submit()
      assert Decimal.equal?(price("north"), 150)
    end

    test "Take off sale is only offered at a place with a price", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices")

      refute has_element?(view, "#unit-off-sale-north-north-back")
    end

    test "Take off sale on a page opened before the line grew changes nothing", %{conn: conn} do
      put_env(:scope_options, {UdinBilling.Test.ScopeOptions, :one_way})
      {:ok, _} = UnitPrices.set(["north"], Decimal.new("150"), %{admin: true})
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices")

      put_env(:scope_options, {UdinBilling.Test.ScopeOptions, :places})
      {:ok, two_way} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})

      assert view |> element("#unit-off-sale-north") |> render_click() =~ "That place is gone."
      assert UnitPrices.current("north").id == two_way.id
    end

    test "a price that isn't a number above zero is refused on its field", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices")

      for bad <- ~w(0 0.00 abc -5 Infinity NaN 1e200000) do
        html =
          view
          |> form("#unit-price-north-north-back", unit: %{price: bad})
          |> render_submit()

        assert html =~ "Enter a price above 0"
      end

      assert is_nil(price("north"))
    end

    test "Save shows only while the price typed isn't the saved one", %{conn: conn} do
      {:ok, _} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices")
      save = "#unit-price-north-north-back button:not(.is-idle)"

      type =
        &(view |> form("#unit-price-north-north-back", unit: %{price: &1}) |> render_change())

      refute has_element?(view, save)
      type.("175")
      assert has_element?(view, save)
      assert Decimal.equal?(price("north"), 150)
      type.("150")
      refute has_element?(view, save)

      type.("175")
      view |> form("#unit-price-north-north-back") |> render_submit()
      refute has_element?(view, save)
      assert Decimal.equal?(price("north"), 175)
    end

    test "a refused price stays in its field, so the admin can fix it", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices")

      view |> form("#unit-price-north-north-back", unit: %{price: "15o"}) |> render_submit()

      assert has_element?(
               view,
               ~s(#unit-row-north-north-back input[name="unit[price]"][value="15o"])
             )
    end

    test "a page opened before the line grew can't price its old half", %{conn: conn} do
      put_env(:scope_options, {UdinBilling.Test.ScopeOptions, :one_way})
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices")

      put_env(:scope_options, {UdinBilling.Test.ScopeOptions, :places})
      {:ok, two_way} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})

      html = view |> form("#unit-price-north", unit: %{price: "90"}) |> render_submit()

      assert html =~ "That place is gone."
      assert has_element?(view, "#unit-row-north-north-back")
      assert UnitPrices.current("north-back").id == two_way.id
    end

    test "names the unit in the language the page is opened in", %{conn: conn} do
      for {lang, name} <- [{"ar", "رحلة واحدة"}, {"en", "Single ride"}] do
        {:ok, view, _html} = live(conn, "/admin/billing/unit-prices?lang=#{lang}")
        assert has_element?(view, "#unit-prices thead", name)
      end
    end

    test "an Arabic admin reads the page and its messages in Arabic", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices?lang=ar")

      assert has_element?(view, "h1", "أسعار الوحدات")
      assert has_element?(view, "#unit-price-south button", "حفظ")

      view |> form("#unit-price-south", unit: %{price: "0"}) |> render_submit()
      assert has_element?(view, "#unit-price-error-south", "اكتب سعرًا أكبر من 0")
    end

    test "a price the server refuses says why in Arabic too", %{conn: conn} do
      put_env(:modes, [:free])
      {:ok, view, _html} = live(conn, "/admin/billing/unit-prices?lang=ar")

      view |> form("#unit-price-south", unit: %{price: "150"}) |> render_submit()

      assert has_element?(view, "#unit-price-error-south", ~s(باقات نوع "لمرة واحدة" متوقفة))
      assert is_nil(price("south"))
    end

    test "is in the navigation when the app prices units", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/admin/billing")

      assert html =~ ~s(href="/admin/billing/unit-prices)
    end

    test "isn't offered when the app doesn't price units", %{conn: conn} do
      put_env(:unit_counter, nil)

      {:ok, _view, html} = live(conn, "/admin/billing")
      refute html =~ "unit-prices"

      assert {:error, {:live_redirect, %{to: "/admin/billing" <> _}}} =
               live(conn, "/admin/billing/unit-prices")
    end
  end

  describe "the bundle editor" do
    test "shows the full price from the place's unit price, and the saving", %{conn: conn} do
      {:ok, _} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})
      {:ok, view, _html} = live(conn, "/admin/billing/plans/new")

      view
      |> form("#plan-form", plan: %{features: %{rides: %{mode: "limited"}}})
      |> render_change()

      type = fn price ->
        plan = %{
          price: price,
          scopes: "north,north-back",
          features: %{rides: %{mode: "limited", limit: "10"}}
        }

        view |> form("#plan-form", plan: plan) |> render_change()
      end

      type.("1050")
      assert has_element?(view, "#plan-saving", "10 × 150")
      assert has_element?(view, "#plan-saving dd", "1500 EGP")
      assert has_element?(view, "#plan-saving .is-saving dd", "450 EGP (30%)")

      # Rounded down: 0.07% is never shown as 1%.
      type.("1499")
      assert has_element?(view, "#plan-saving .is-saving dd", "1 EGP (0%)")

      # No saving to promise.
      type.("1500")
      refute has_element?(view, "#plan-saving .is-saving")
      assert has_element?(view, "#plan-saving dd", "Nothing")

      # Until there is a price, only the full one.
      type.("")
      assert has_element?(view, "#plan-saving dd", "1500 EGP")
      refute has_element?(view, "#plan-saving", "Buyers save")
    end

    test "a place without a unit price is refused in the admin's language, with a link to set it",
         %{conn: conn} do
      for {lang, refusal} <- [
            {"en", "set the unit price of this place first"},
            {"ar", "حدد سعر الوحدة لهذا المكان أولًا"}
          ] do
        {:ok, view, _html} = live(conn, "/admin/billing/plans/new?lang=#{lang}")

        view
        |> form("#plan-form", plan: %{features: %{rides: %{mode: "limited"}}})
        |> render_change()

        html =
          view
          |> form("#plan-form",
            plan: %{
              code: "south-pack",
              name: %{en: "South pack", ar: "باقة الجنوب"},
              price: "500",
              scopes: "south",
              features: %{rides: %{mode: "limited", limit: "5"}}
            }
          )
          |> render_submit()

        assert html =~ refusal
        assert html =~ ~s(href="/admin/billing/unit-prices)
      end

      refute Plan |> Ash.Query.filter(code == "south-pack") |> Ash.read_one!(authorize?: false)
    end
  end

  describe "the plans list" do
    test "leaves out the unit plans, which have their own page", %{conn: conn} do
      {:ok, unit} = UnitPrices.set(@north, Decimal.new("150"), %{admin: true})

      {:ok, _view, html} = live(conn, "/admin/billing")

      refute html =~ unit.code
      refute html =~ "Single ride North line"
    end
  end
end
