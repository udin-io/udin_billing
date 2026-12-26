defmodule UdinBilling.Web.WebhooksLiveTest do
  use UdinBilling.ConnCase

  alias UdinBilling.{Purchases, Webhooks}

  setup do
    %{conn: admin_conn()}
  end

  defp failed_event(error) do
    ProviderEvent
    |> Ash.Changeset.for_create(:receive, %{
      provider: "fake",
      event_id: "evt-#{System.unique_integer([:positive])}",
      event_type: :payment_succeeded,
      reference: "ref-unknown",
      event: %{"type" => "payment_succeeded"}
    })
    |> Ash.create!(authorize?: false)
    |> Ash.Changeset.for_update(:mark_failed, %{error: error})
    |> Ash.update!(authorize?: false)
  end

  @tag :sensitive
  test "an admin replays a failed message, and it is applied once its cause is fixed", %{
    conn: conn
  } do
    user = user_fixture()
    plan = plan_fixture(%{features: %{"rides" => 5}})
    {:ok, purchase} = Purchases.start(user.id, plan.id, "fake")

    # The payment arrives before the purchase knows its order number.
    {:ok, :failed} =
      Webhooks.handle(
        "fake",
        %{
          "event_id" => "evt-order-9",
          "type" => "payment_succeeded",
          "provider_ref" => "order-9",
          "amount" => "150.00",
          "currency" => "EGP"
        },
        %{"x-fake-signature" => "a-long-test-secret-value"}
      )

    [event] = Ash.read!(ProviderEvent, authorize?: false)
    row = "#event-#{event.id}"

    page =
      conn
      |> visit("/admin/billing/webhooks")
      |> assert_has(row, text: "unknown_purchase")
      |> click_button("#{row} button", "Replay")
      |> assert_has("[role=status]", text: "it still can't be applied")
      |> assert_has(row, text: "tried 2 times")
      |> click_link("processed")
      |> assert_has("p", text: "No processed messages")

    assert UdinBilling.Access.remaining(UdinBilling.access(user.id), "rides") == 0
    {:ok, _} = Purchases.attach_provider_ref(purchase, "order-9")

    page
    |> click_link("failed")
    |> click_button("#{row} button", "Replay")
    |> assert_has("[role=status]", text: "The message was applied")
    |> refute_has(row)
    |> click_link("processed")
    |> assert_has(row, text: "order-9")

    assert UdinBilling.Access.remaining(UdinBilling.access(user.id), "rides") == 5
  end

  defp own_catalog do
    for table <- ~w(billing_plan_features billing_plans billing_features),
        do: UdinBilling.TestRepo.delete_all(table)

    Ash.create!(
      Feature,
      %{key: "tokens", kind: :counter, name: %{"en" => "Tokens", "ar" => "رموز"}},
      authorize?: false
    )

    plan_fixture(%{
      code: "gold",
      name: %{"en" => "Gold", "ar" => "ذهبية"},
      price: Decimal.new(75),
      features: %{"tokens" => 40}
    })
  end

  describe "dashboard language" do
    test "?lang=ar shows heading, intro, header, help and button in Arabic", %{conn: conn} do
      event = failed_event("unknown purchase")
      {:ok, view, html} = live(conn, "/admin/billing/webhooks?lang=ar")

      assert has_element?(view, "h1", "رسائل مزوّد الدفع")
      assert has_element?(view, ".ub-note", "يرسل مزوّد الدفع رسالة")
      assert has_element?(view, "th", "المرجع")
      assert has_element?(view, "#event-#{event.id} button", "إعادة التطبيق")
      assert has_element?(view, "#status-help", "لم يمكن تطبيقها")
      assert has_element?(view, "#event-#{event.id} .ub-badge", "فاشلة")
      assert html =~ "نجحت عملية الدفع"
    end

    test "the example in the help comes from the catalog", %{conn: conn} do
      own_catalog()
      {:ok, _view, html} = live(conn, "/admin/billing/webhooks")
      assert html =~ "to the plan gold"
      refute html =~ ~r/reel|ride|recipe|bundle/i

      {:ok, _view, html} = live(conn, "/admin/billing/webhooks?lang=ar")
      assert html =~ "إلى الباقة gold"
    end

    test "raw message stays left to right data", %{conn: conn} do
      event = failed_event("x")
      {:ok, view, _html} = live(conn, "/admin/billing/webhooks?lang=ar")
      assert has_element?(view, "#event-#{event.id} pre[dir=ltr]", "payment_succeeded")
    end

    test "links keep the language", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/admin/billing/webhooks?lang=ar")
      assert has_element?(view, ~s(a[href*="status=processed"][href*="lang=ar"]))
    end

    test "empty state and replay flash are in the chosen language", %{conn: conn} do
      event = failed_event("unknown purchase")
      {:ok, view, _html} = live(conn, "/admin/billing/webhooks?lang=ar")

      html = view |> element("#event-#{event.id} button", "إعادة التطبيق") |> render_click()
      assert html =~ "أُعيد التطبيق"

      {:ok, view, _html} = live(conn, "/admin/billing/webhooks?lang=ar&status=processed")
      assert render(view) =~ "لا توجد رسائل مطبّقة."
    end
  end
end
