if Code.ensure_loaded?(Phoenix.LiveView) do
  defmodule UdinBilling.Web.UnitPricesLive do
    @moduledoc """
    Sets the price of one unit at each place the app offers (e.g. one ride on each
    line), apart from the bundles. See `UdinBilling.UnitPrices` for what saving does.

    ## Layout
    One row per place (`UdinBilling.Config.scope_options/0`): its name, the price in the
    field it's edited in, and how many bundles are on sale there. A place still to set up
    says what it needs under its name, its empty price field is marked, and a line above
    the table counts them. Each row saves on its own, so a mistake on one line never blocks
    the others. An empty price is refused: selling stops only through "Take off sale",
    which a priced row offers and which asks first, so nobody stops it by clearing the
    field by mistake.

    Shown only when the app prices units (`:unit_counter` with `:scope_options`). Every
    text is in the `unit_prices` gettext domain.
    """
    use Phoenix.LiveView
    use Gettext, backend: UdinBilling.Gettext

    on_mount {UdinBilling.Web.Auth, :unit_prices}

    import UdinBilling.Web.Components

    alias UdinBilling.{Config, UnitPrices}
    alias UdinBilling.Web.{Fields, PlanForm}

    @impl true
    # `errors` and `typed` are by place key. `typed` is what differs from the saved price: a
    # refused row keeps it with its message, so the admin can fix it.
    def mount(_params, _session, socket),
      do: {:ok, assign(socket, errors: %{}, typed: %{})}

    # Loaded here, not in `mount/3`: the auth hook sets the page's language when the params
    # arrive, and the unit's name is in it.
    @impl true
    def handle_params(_params, _uri, socket), do: {:noreply, load(socket)}

    @impl true
    def handle_event("edit", %{"unit" => %{"place" => key, "price" => text}}, socket) do
      saved =
        Enum.find_value(socket.assigns.places, "", fn place ->
          if place.key == key, do: Fields.decimal_text(place.price)
        end)

      socket = clear_error(socket, key)

      {:noreply,
       if(text == saved,
         do: socket,
         else: assign(socket, :typed, Map.put(socket.assigns.typed, key, text))
       )}
    end

    def handle_event("save", %{"unit" => %{"place" => key, "price" => text}}, socket) do
      # Read again: the page may have been opened before this place changed or was removed.
      socket = load(socket)

      with {:ok, place} <- find_place(socket.assigns.places, key),
           {:ok, price} <- parse_price(text),
           {:ok, _plan} <- UnitPrices.set(place.scopes, price, socket.assigns.ub_actor) do
        {:noreply,
         socket
         |> clear_error(key)
         |> load()
         |> put_flash(:info, dgettext("unit_prices", "Saved."))}
      else
        {:error, :no_price} ->
          {:noreply, put_error(socket, key, text, dgettext("unit_prices", "Enter a price"))}

        {:error, :bad_price} ->
          {:noreply,
           put_error(
             socket,
             key,
             text,
             dgettext("unit_prices", "Enter a price above 0, like 150 or 99.5")
           )}

        {:error, :unknown_place} ->
          {:noreply, put_flash(socket, :error, dgettext("unit_prices", "That place is gone."))}

        {:error, error} ->
          {:noreply, put_error(socket, key, text, error_text(error, socket.assigns.ub_lang))}
      end
    end

    def handle_event("take_off_sale", %{"place" => key}, socket) do
      socket = load(socket)

      with {:ok, place} <- find_place(socket.assigns.places, key),
           {:ok, nil} <- UnitPrices.set(place.scopes, nil, socket.assigns.ub_actor) do
        {:noreply,
         socket
         |> clear_error(key)
         |> load()
         |> put_flash(
           :info,
           dgettext("unit_prices", "%{place} is off sale for one %{unit}.",
             place: place.label,
             unit: socket.assigns.unit
           )
         )}
      else
        {:error, :unknown_place} ->
          {:noreply, put_flash(socket, :error, dgettext("unit_prices", "That place is gone."))}

        {:error, error} ->
          {:noreply, put_flash(socket, :error, error_text(error, socket.assigns.ub_lang))}
      end
    end

    @impl true
    def render(assigns) do
      ~H"""
      <.shell
        base={@ub_base}
        lang={@ub_lang}
        current={@ub_current}
        dev_tools={@ub_dev_tools}
        active={:unit_prices}
        title={gettext("Unit prices")}
        flash={@flash}
      >
        <p class="ub-lead">
          {dgettext(
            "unit_prices",
            "Set a price for each place before selling plans there. Buyers see what a plan saves them against it. Changing a price never changes what buyers already paid."
          )}
        </p>

        <div class="ub-table-wrap ub-prices">
          <p :if={@missing > 0} class="ub-prices-status" id="unit-prices-missing">
            {dgettext("unit_prices", "%{missing} of %{total} places need setting up.",
              missing: @missing,
              total: length(@places)
            )}
          </p>
          <table class="ub-table" id="unit-prices">
            <thead>
              <tr>
                <th>{dgettext("unit_prices", "Place")}</th>
                <th>{dgettext("unit_prices", "%{unit} price", unit: @unit)}</th>
                <th>{dgettext("unit_prices", "Plans on sale")}</th>
                <th><span class="ub-sr-only">{dgettext("unit_prices", "Take off sale")}</span></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={place <- @places} id={"unit-row-#{row_id(place)}"}>
                <th scope="row">
                  {place.label}
                  <span :if={needs = needs(place)} class="ub-missing">{needs}</span>
                </th>
                <td>
                  <.price_form
                    place={place}
                    unit={@unit}
                    typed={@typed[place.key]}
                    error={@errors[place.key]}
                  />
                </td>
                <td>
                  <span class="ub-prices-label">{dgettext("unit_prices", "Plans on sale")}</span>
                  {place.bundles}
                </td>
                <td class="ub-prices-action">
                  <.button
                    :if={place.price}
                    id={"unit-off-sale-#{row_id(place)}"}
                    variant="ghost"
                    phx-click="take_off_sale"
                    phx-value-place={place.key}
                    data-confirm={
                      dgettext(
                        "unit_prices",
                        "Stop selling one %{unit} at %{place}? Plans there stay on sale, but no new plan can be made there until it has a price again. Buyers keep what they bought.",
                        unit: @unit,
                        place: place.label
                      )
                    }
                  >
                    {dgettext("unit_prices", "Take off sale")}
                  </.button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </.shell>
      """
    end

    attr :place, :map, required: true
    attr :unit, :string, required: true
    attr :typed, :string, default: nil, doc: "What the admin typed and hasn't saved"
    attr :error, :string, default: nil

    # The price where it's edited: one field with its currency. Save shows once the field
    # differs from the saved price, so a page of prices isn't a page of buttons.
    defp price_form(assigns) do
      assigns =
        assign(assigns,
          id: row_id(assigns.place),
          value: assigns.typed || Fields.decimal_text(assigns.place.price)
        )

      ~H"""
      <form
        id={"unit-price-#{@id}"}
        phx-change="edit"
        phx-submit="save"
        class={["ub-price-form", @error && "has-error"]}
        novalidate
      >
        <input type="hidden" name="unit[place]" value={@place.key} />
        <label for={"unit-price-input-#{@id}"} class="ub-sr-only">
          {dgettext("unit_prices", "%{unit} price at %{place}", unit: @unit, place: @place.label)}
        </label>
        <div class={["ub-money", is_nil(@place.price) && "is-missing"]} dir="ltr">
          <input
            type="text"
            id={"unit-price-input-#{@id}"}
            name="unit[price]"
            value={@value}
            inputmode="decimal"
            autocomplete="off"
            aria-invalid={@error && "true"}
            aria-describedby={@error && "unit-price-error-#{@id}"}
          />
          <span>{currency(@place)}</span>
        </div>
        <%!-- Hidden, not removed: it keeps its space, and Enter still submits the form. --%>
        <.button type="submit" variant="primary" class={is_nil(@typed) && "is-idle"}>
          {dgettext("unit_prices", "Save")}
        </.button>
        <p :if={@error} id={"unit-price-error-#{@id}"} class="ub-error" role="alert">{@error}</p>
      </form>
      """
    end

    defp currency(%{plan: %{currency: currency}}) when is_binary(currency), do: currency
    defp currency(_place), do: Config.default_currency()

    defp load(socket) do
      {:ok, places} = UnitPrices.list(socket.assigns.ub_actor)

      places = Enum.map(places, &Map.put(&1, :key, PlanForm.scopes_value(&1.scopes)))

      assign(socket,
        places: places,
        missing: Enum.count(places, &missing?/1),
        unit: Map.fetch!(Config.unit_name(), socket.assigns.ub_lang)
      )
    end

    # A place still needs setting up without a unit price or without a bundle on sale.
    defp missing?(place), do: needs(place) != nil

    defp needs(%{price: nil, bundles: 0}),
      do: dgettext("unit_prices", "Needs a price and a plan")

    defp needs(%{price: nil}), do: dgettext("unit_prices", "Needs a price")
    defp needs(%{bundles: 0}), do: dgettext("unit_prices", "Needs a plan")
    defp needs(_place), do: nil

    defp find_place(places, key) do
      case Enum.find(places, &(&1.key == key)) do
        nil -> {:error, :unknown_place}
        place -> {:ok, place}
      end
    end

    # Digits only: Decimal.parse/1 alone also takes "Infinity", "NaN" and exponents like
    # "1e200000", which crash the page. An empty field has its own message.
    defp parse_price(text) do
      case Fields.text(text) do
        nil ->
          {:error, :no_price}

        trimmed ->
          if trimmed =~ ~r/\A\d+(\.\d+)?\z/, do: above_zero(trimmed), else: {:error, :bad_price}
      end
    end

    defp above_zero(digits) do
      price = Decimal.new(digits)
      if Decimal.gt?(price, 0), do: {:ok, price}, else: {:error, :bad_price}
    end

    defp clear_error(socket, key) do
      assign(socket,
        errors: Map.delete(socket.assigns.errors, key),
        typed: Map.delete(socket.assigns.typed, key)
      )
    end

    defp put_error(socket, key, typed, message) do
      assign(socket,
        errors: Map.put(socket.assigns.errors, key, message),
        typed: Map.put(socket.assigns.typed, key, typed)
      )
    end

    defp error_text(:forbidden, _lang),
      do: dgettext("unit_prices", "Only admins can change prices.")

    defp error_text(error, lang),
      do: error |> error_messages(lang) |> Map.values() |> Enum.join(", ")

    # An HTML id from the place's scopes: letters, digits and dashes only.
    defp row_id(place), do: place.scopes |> Enum.join("-") |> String.replace(~r/[^\w-]/u, "")
  end
end
