defmodule UdinBilling.UnitPrices do
  @moduledoc """
  The price of one unit at each place the app offers (e.g. one ride on a line).

  ## Why
  An app that sells bundles per place often sells a single unit there too, and a bundle's
  full price is that unit price times its units. Admins set it once per place on the
  dashboard's unit prices page, apart from the bundles, so a line with three bundles still
  has one single price. `list/1` also counts each place's bundles on sale, so the page
  can point at places that still need a price or a bundle.

  ## How it works
  A place's unit is a hidden plan (`listed: false`) of one unit of `:unit_counter`, valid
  for a day, limited to the place's scopes and marked with `metadata["unit_for"]` (the
  place's scopes joined by commas). Being a plan, it's bought through the same checkout,
  refunds and reports as any bundle. `set/3` keeps one active plan per place:

    * no plan yet: creates it,
    * the same price: changes nothing,
    * a new price, never sold: updates the plan,
    * a new price, sold: a new version, and the old one goes off sale (a sold plan's
      terms never change, see `UdinBilling.Validations.TermsLockedWhenSold`),
    * no price: takes the place's unit off sale.

  A place's ids may come in any order (they're sorted, see `UdinBilling.Plan`). They
  shouldn't change while it has a price: the price stays on the old ids. An app offers a
  place once its ids are final, and asks `UdinBilling.ScopeUse` before deleting one.

  The plan's name is the unit's name and the place's label in every locale, refreshed on
  each save so a renamed place shows its new name.
  """
  require Ash.Query

  alias UdinBilling.{Admin, Config, Plan}

  @marker "unit_for"

  @typedoc "A place and its unit price, see `list/1`."
  @type place :: %{
          label: String.t(),
          scopes: [String.t()],
          price: Decimal.t() | nil,
          plan: struct() | nil,
          bundles: non_neg_integer()
        }

  @doc """
  The active unit plan of the place that `scope` belongs to, or nil when it has no price.
  For apps selling a single unit (e.g. a single ride). Reads only.
  """
  @spec current(String.t()) :: struct() | nil
  def current(scope) when is_binary(scope) do
    units()
    |> Ash.Query.filter(fragment("? = ANY(?)", ^scope, scopes))
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(authorize?: false)
  end

  @doc "True when `plan` (saved, or read from a catalog) is a unit plan, active or not."
  @spec unit_plan?(%{:metadata => map() | nil, optional(atom()) => term()}) :: boolean()
  def unit_plan?(%{metadata: metadata}), do: Map.has_key?(metadata || %{}, @marker)

  @doc "True when the place `scopes` (all of its scopes, in order) has a unit price."
  @spec priced?([String.t()]) :: boolean()
  def priced?(scopes), do: for_place(scopes) != nil

  @doc "The active unit plan of exactly the place `scopes` (in any order), or nil."
  @spec for_place([String.t()]) :: struct() | nil
  def for_place(scopes), do: current_for(Plan.place_key(scopes))

  @doc """
  The unit price of each place, by its form value (scopes joined by commas), for screens
  that show it next to a place. Reads only.
  """
  @spec prices() :: %{String.t() => Decimal.t()}
  def prices do
    units() |> Ash.read!(authorize?: false) |> Map.new(&{&1.metadata[@marker], &1.price})
  end

  @doc "Every place the app offers (`Config.scope_options/0`) with its unit price or nil."
  @spec list(term()) :: {:ok, [place()]} | {:error, :forbidden}
  def list(actor) do
    with :ok <- Admin.authorize(actor) do
      by_place = units() |> Ash.read!(authorize?: false) |> Map.new(&{&1.metadata[@marker], &1})
      bundles = bundles_by_place()

      {:ok,
       for option <- Config.scope_options() do
         key = Plan.place_key(option.scopes)
         plan = by_place[key]

         %{
           label: option.label,
           scopes: option.scopes,
           price: plan && plan.price,
           plan: plan,
           bundles: Map.get(bundles, key, 0)
         }
       end}
    end
  end

  @doc """
  Sets the unit price of the place `scopes` (nil takes its unit off sale) as `actor`, an
  admin. Returns the place's active unit plan, or nil when there's none left.
  """
  @spec set([String.t()], Decimal.t() | nil, term()) ::
          {:ok, struct() | nil} | {:error, :forbidden | term()}
  def set(scopes, price, actor) do
    with :ok <- Admin.authorize(actor) do
      scopes = Plan.normalize_scopes(scopes)
      key = Plan.place_key(scopes)

      UdinBilling.Transaction.run([Plan, UdinBilling.PlanFeature], fn ->
        apply_price(current_for(key), scopes, key, price, actor)
      end)
    end
  end

  # -- applying a price -------------------------------------------------------

  defp apply_price(nil, _scopes, _key, nil, _actor), do: {:ok, nil}

  defp apply_price(plan, _scopes, _key, nil, actor) do
    with {:ok, _off} <- Admin.deactivate_plan(plan, actor), do: {:ok, nil}
  end

  defp apply_price(nil, scopes, key, price, actor),
    do: Admin.create_plan(new_attrs(scopes, key, price), actor)

  defp apply_price(plan, scopes, key, price, actor) do
    cond do
      Decimal.equal?(plan.price, price) and plan.name == names(key) ->
        {:ok, plan}

      Decimal.equal?(plan.price, price) or not Plan.sold?(plan.id) ->
        Admin.update_plan(plan, %{price: price, name: names(key)}, actor)

      true ->
        with {:ok, %{new: new}} <-
               Admin.replace_plan(plan, new_attrs(scopes, key, price), actor),
             do: {:ok, new}
    end
  end

  # Off-sale versions keep their codes, so a new one takes the first that is free.
  defp new_attrs(scopes, key, price) do
    %{
      code: Plan.free_code("unit-#{short_hash(key)}-v1"),
      name: names(key),
      kind: :one_time,
      price: price,
      validity_unit: :day,
      validity_count: 1,
      features: %{Config.unit_counter() => 1},
      scopes: scopes,
      listed: false,
      metadata: %{@marker => key}
    }
  end

  # "Single ride North line" in each locale: the unit's name, then the place's label.
  defp names(key) do
    label =
      Enum.find_value(Config.scope_options(), key, fn option ->
        if Plan.place_key(option.scopes) == key, do: option.label
      end)

    Map.new(Config.unit_name(), fn {locale, unit} -> {locale, "#{unit} #{label}"} end)
  end

  # -- reading ----------------------------------------------------------------

  # Active unit plans: hidden, and marked with the place they price.
  defp units do
    Plan
    |> Ash.Query.filter(
      status == :active and listed == false and not is_nil(get_path(metadata, [@marker]))
    )
  end

  defp current_for(key) do
    units()
    |> Ash.Query.filter(get_path(metadata, [@marker]) == ^key)
    |> Ash.Query.sort(inserted_at: :desc)
    |> Ash.Query.limit(1)
    |> Ash.read_one!(authorize?: false)
  end

  # Bundles on sale per place (the plans for sale, `Plan :purchasable`), by exact scopes.
  defp bundles_by_place do
    Plan
    |> Ash.Query.for_read(:purchasable)
    |> Ash.Query.select([:scopes])
    |> Ash.read!(authorize?: false)
    |> Enum.reject(&(&1.scopes == []))
    |> Enum.frequencies_by(&Plan.place_key(&1.scopes))
  end

  defp short_hash(key),
    do: :sha256 |> :crypto.hash(key) |> Base.encode16(case: :lower) |> binary_part(0, 10)
end
