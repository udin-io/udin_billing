defmodule UdinBilling.Plan do
  @moduledoc """
  Something sold or given: its price, how long it lasts, how often its counters reset,
  and which features it includes.

  ## Fields
    * `kind` - `:free` (the single default plan everyone has), `:one_time` or
      `:recurring`. Only kinds in `config :udin_billing, :modes` can be created.
    * `sold_through` - `:direct` (default: a payment provider charges `price`, e.g. Paymob)
      or `:stores` (the App Store and Google Play charge their own price per country). A
      store plan has no `price`, `currency` or `original_price`, needs
      `provider_product_ids`, and its purchases record no amount
      (`UdinBilling.Changes.StorePlanHasNoPrice`).
    * `validity_unit` / `validity_count` - how long access lasts: a one-time bundle's
      length, or a subscription's billing period. Both nil = never ends.
    * `cycle_unit` / `cycle_count` - how often counters reset, from each user's own start
      date. Both nil = counters are granted once for the whole validity. A yearly plan
      with monthly counters: validity 1 year, cycle 1 month.
    * `features` - the plan's value per catalog feature, e.g.
      `%{"reel_imports" => 15, "share_recipe" => true}`. Set it through the `features`
      argument of create/update; it's validated against `UdinBilling.Feature` and stored
      both normalized (`UdinBilling.PlanFeature`) and here for fast reads.
    * `provider_product_ids` - the id(s) each provider knows the plan by, a string or a
      list, e.g. `%{"revenuecat" => ["basic_monthly", "basic_monthly:monthly"]}` (App
      Store id and Google Play `product:base_plan` id).
    * `scopes` - where the plan's units can be spent, as ids the app chooses (Family-Corp:
      the ids of one route and its return route). Empty = anywhere. Saved sorted and
      without repeats, so the order the app sends them in never matters. A spend names its
      scope (`UdinBilling.Quotas.consume/3` with `scope:`) and only uses units valid for it.
      Copied onto each purchase like the other terms.
    * `listed` - shown in the plans for sale (`UdinBilling.plans_for_sale/0`). An unlisted
      plan can still be bought by id, e.g. a single item the app sells from its own screen.
    * `metadata` - display data the billing logic never reads (e.g. `"recommended" => true`).

  ## Editing and deactivating
  Purchases and subscriptions copy the plan's terms when they start, so editing a plan
  never changes what a buyer has. Deactivating only takes a plan off sale.

  Examples:

      # ReelsChef Basic, yearly with monthly counters
      %{code: "basic_yearly", kind: :recurring, price: 1980, validity_unit: :year,
        validity_count: 1, cycle_unit: :month, cycle_count: 1,
        features: %{"reel_imports" => 15, "share_recipe" => true}}

      # ReelsChef single reel (never expires)
      %{code: "one_reel", kind: :one_time, price: 15, features: %{"reel_imports" => 1}}

      # Family-Corp weekly bundle
      %{code: "weekly", kind: :one_time, price: 150, validity_unit: :week,
        validity_count: 1, features: %{"rides" => 10}}
  """
  use Ash.Resource,
    domain: UdinBilling.Domain,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  require Ash.Query

  @type unit :: :day | :week | :month | :year
  @type period_label :: :daily | :weekly | :monthly | :yearly | :custom | :unlimited

  @units [:day, :week, :month, :year]

  @editable_fields [
    :code,
    :name,
    :description,
    :kind,
    :sold_through,
    :price,
    :currency,
    :validity_unit,
    :validity_count,
    :cycle_unit,
    :cycle_count,
    :provider_product_ids,
    :status,
    :is_default,
    :sort_order,
    :metadata,
    :after_subscription,
    :original_price,
    :scopes,
    :listed
  ]

  postgres do
    # timestamptz columns: `now()` is already an absolute time. AshPostgres' default
    # ("now() AT TIME ZONE 'utc'") is meant for columns without a time zone and is read back
    # shifted when the database session isn't UTC (Family-Corp's is Africa/Cairo).
    migration_defaults inserted_at: "fragment(\"now()\")", updated_at: "fragment(\"now()\")"
    table "billing_plans"
    repo Application.compile_env!(:udin_billing, :repo)

    identity_wheres_to_sql single_default: "is_default = true"
  end

  actions do
    defaults [:read]

    create :create do
      primary? true
      accept @editable_fields
      argument :features, :map, default: %{}
      change UdinBilling.Changes.NormalizeScopes
      change UdinBilling.Changes.DefaultCycle
      change UdinBilling.Changes.StorePlanHasNoPrice
      change UdinBilling.Changes.SyncPlanFeatures
    end

    update :update do
      primary? true
      accept @editable_fields
      argument :features, :map
      require_atomic? false
      change UdinBilling.Changes.NormalizeScopes
      change UdinBilling.Changes.DefaultCycle
      change UdinBilling.Changes.StorePlanHasNoPrice
      change UdinBilling.Changes.SyncPlanFeatures
    end

    update :activate do
      require_atomic? false
      change set_attribute(:status, :active)
    end

    update :deactivate do
      require_atomic? false
      change set_attribute(:status, :inactive)
    end

    read :purchasable do
      description "Active, listed paid plans for sale, in display order."
      filter expr(status == :active and kind != :free and listed == true)
      prepare build(sort: [sort_order: :asc, price: :asc])
    end

    read :default_plan do
      get? true
      filter expr(is_default == true and status == :active)
    end

    read :with_provider_products do
      description "Plans that list product ids for a provider."
      argument :provider, :string, allow_nil?: false
      filter expr(not is_nil(get_path(provider_product_ids, [^arg(:provider)])))
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :update]) do
      authorize_if UdinBilling.Checks.Admin
    end
  end

  validations do
    # Only when the kind is set or changed, so a plan whose kind was later disabled can
    # still be edited or deactivated.
    validate UdinBilling.Validations.EnabledMode, where: [changing(:kind)]
    validate UdinBilling.Validations.UniqueProductIds, where: [changing(:provider_product_ids)]
    validate UdinBilling.Validations.TermsLockedWhenSold, on: [:update]
    validate {UdinBilling.Validations.Translations, attribute: :name, required: true}
    validate {UdinBilling.Validations.Translations, attribute: :description}

    validate match(:currency, ~r/\A[A-Z]{3}\z/),
      message: "currency must be an uppercase ISO 4217 code, e.g. EGP"

    validate UdinBilling.Validations.CurrencyAllowed, where: [changing(:currency)]

    validate present(:validity_count), where: [present(:validity_unit)]
    validate present(:validity_unit), where: [present(:validity_count)]
    validate present(:cycle_count), where: [present(:cycle_unit)]
    validate present(:cycle_unit), where: [present(:cycle_count)]

    validate present([:validity_unit, :validity_count]),
      where: [attribute_equals(:kind, :recurring)],
      message: "recurring plans need a billing period"

    validate UdinBilling.Validations.CycleWithinPeriod
    validate UdinBilling.Validations.ResetsAllowed

    validate compare(:price, less_than_or_equal_to: 0),
      where: [attribute_equals(:kind, :free)],
      message: "free plans must cost 0"

    validate attribute_equals(:sold_through, :direct),
      where: [attribute_equals(:kind, :free)],
      message: "the free plan isn't sold through the app stores"

    # Currency isn't checked here: a direct plan without one gets the default currency when
    # it's saved, after these validations run.
    validate present(:price),
      where: [attribute_equals(:sold_through, :direct)],
      message: "plans sold directly need a price"

    validate compare(:price, greater_than: 0),
      where: [
        attribute_does_not_equal(:kind, :free),
        attribute_equals(:sold_through, :direct)
      ],
      message: "paid plans must have a price"

    validate UdinBilling.Validations.StorePlanNeedsProductIds

    validate UdinBilling.Validations.OriginalPriceAbovePrice

    validate UdinBilling.Validations.ScopeRequired

    validate UdinBilling.Validations.UnitPriceRequired

    validate attribute_equals(:kind, :free),
      where: [attribute_equals(:is_default, true)],
      message: "only a free plan can be the default"
  end

  attributes do
    uuid_primary_key :id

    attribute :code, :string, allow_nil?: false, public?: true
    attribute :name, :map, allow_nil?: false, public?: true, description: "Locale => text"
    attribute :description, :map, allow_nil?: false, default: %{}, public?: true

    attribute :kind, :atom,
      allow_nil?: false,
      constraints: [one_of: [:free, :one_time, :recurring]],
      public?: true

    attribute :original_price, :decimal,
      public?: true,
      description: """
      The price before a sale, shown crossed out next to `price`. Display only: buyers
      always pay `price`. Higher than `price` when set; may change on a plan with buyers.
      """

    attribute :sold_through, :atom,
      allow_nil?: false,
      default: :direct,
      constraints: [one_of: [:direct, :stores]],
      public?: true,
      description: "Who charges the buyer: a payment provider at `price`, or the app stores"

    # Empty on plans sold through the app stores, which charge their own price.
    attribute :price, :decimal,
      default: Decimal.new(0),
      constraints: [min: 0],
      public?: true

    attribute :currency, :string,
      default: &UdinBilling.Config.default_currency/0,
      public?: true

    attribute :validity_unit, :atom, constraints: [one_of: @units], public?: true
    attribute :validity_count, :integer, constraints: [min: 1], public?: true
    attribute :cycle_unit, :atom, constraints: [one_of: @units], public?: true
    attribute :cycle_count, :integer, constraints: [min: 1], public?: true

    attribute :features, :map,
      allow_nil?: false,
      default: %{},
      public?: true,
      writable?: false,
      description: "Derived from plan_features: key => true/false/limit/\"unlimited\""

    attribute :provider_product_ids, :map, allow_nil?: false, default: %{}, public?: true

    attribute :status, :atom,
      allow_nil?: false,
      default: :active,
      constraints: [one_of: [:active, :inactive]],
      public?: true

    attribute :is_default, :boolean, allow_nil?: false, default: false, public?: true

    attribute :after_subscription, :atom,
      allow_nil?: false,
      default: :continue,
      constraints: [one_of: [:continue, :fresh_start]],
      public?: true,
      description: """
      Free plan only: what a user gets back on the free plan after a subscription ends.
      `:continue` - the free allowance carries on: units used before stay used and a
      lifetime allowance is never given again. `:fresh_start` - a new free allowance
      each time a subscription ends (lifetime units again, or a new cycle from that day).
      A subscription ends once its store grace period is over too, and a refunded one
      never counts.
      """

    attribute :scopes, {:array, :string},
      allow_nil?: false,
      default: [],
      public?: true,
      description: "Where its units can be spent, ids chosen by the app (empty = anywhere)"

    attribute :listed, :boolean,
      allow_nil?: false,
      default: true,
      public?: true,
      description: "Shown in the plans for sale; an unlisted plan is still bought by id"

    attribute :sort_order, :integer, allow_nil?: false, default: 0, public?: true
    attribute :metadata, :map, allow_nil?: false, default: %{}, public?: true

    timestamps(public?: true, type: AshPostgres.TimestamptzUsec)
  end

  relationships do
    has_many :feature_values, UdinBilling.PlanFeature, public?: true
  end

  identities do
    identity :unique_code, [:code]
    identity :single_default, [:is_default], where: expr(is_default == true)
  end

  @doc """
  When access bought at `from` ends under `terms` (a plan, purchase or subscription), or
  nil if it never does. Calendar-aware: a month from Jan 31 ends Feb 28/29.
  """
  @spec expires_at(map(), DateTime.t()) :: DateTime.t() | nil
  def expires_at(%{validity_unit: nil}, _from), do: nil

  def expires_at(%{validity_unit: unit, validity_count: count}, %DateTime{} = from),
    do: DateTime.shift(from, [{unit, count}])

  @doc """
  Display label of the validity: `:daily`, `:weekly`, `:monthly`, `:yearly` for one unit,
  `:custom` otherwise, `:unlimited` when it never ends.
  """
  @spec period_label(map()) :: period_label()
  def period_label(%{validity_unit: nil}), do: :unlimited
  def period_label(%{validity_unit: :day, validity_count: 1}), do: :daily
  def period_label(%{validity_unit: :week, validity_count: 1}), do: :weekly
  def period_label(%{validity_unit: :month, validity_count: 1}), do: :monthly
  def period_label(%{validity_unit: :year, validity_count: 1}), do: :yearly
  def period_label(%{}), do: :custom

  # Paid purchases count even after a refund; pending, failed or cancelled checkouts don't,
  # so an abandoned checkout never locks a plan.
  @sold_statuses [:paid, :refund_required, :refunded]

  @doc """
  True when anyone bought `plan_id`: a paid (or later refunded) purchase or any
  subscription references it. Sold plans keep their terms: see
  `UdinBilling.Validations.TermsLockedWhenSold`.
  """
  @spec sold?(Ecto.UUID.t() | nil) :: boolean()
  def sold?(nil), do: false
  def sold?(plan_id), do: MapSet.member?(sold_ids([plan_id]), plan_id)

  @doc "The ids among `plan_ids` that anyone bought (see `sold?/1`), in two queries."
  @spec sold_ids([Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def sold_ids([]), do: MapSet.new()

  def sold_ids(plan_ids) do
    purchases =
      UdinBilling.Purchase
      |> Ash.Query.filter(plan_id in ^plan_ids and status in ^@sold_statuses)

    subscriptions = Ash.Query.filter(UdinBilling.Subscription, plan_id in ^plan_ids)

    # One row per plan, not one per sale: the dashboard calls this on every page load.
    [purchases, subscriptions]
    |> Enum.flat_map(fn query ->
      query
      |> Ash.Query.distinct([:plan_id])
      |> Ash.Query.select([:plan_id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.plan_id)
    end)
    |> MapSet.new()
  end

  @doc """
  A translated field (`:name`, `:description`) of a plan or feature for `locale`, falling
  back to the default locale, then any translation (`UdinBilling.Translations.get/2`).
  """
  @spec localized(map(), :name | :description, String.t() | nil) :: String.t() | nil
  def localized(record, field, locale) when field in [:name, :description],
    do: UdinBilling.Translations.get(Map.fetch!(record, field), locale)

  @doc """
  The plan (active or not) a provider product id belongs to, or nil. Inactive plans count:
  a store keeps renewing a product until it's removed from sale there.
  """
  @spec by_product_id(String.t(), String.t()) :: struct() | nil
  def by_product_id(provider, product_id) do
    __MODULE__
    |> Ash.Query.for_read(:with_provider_products, %{provider: provider})
    |> Ash.read!(authorize?: false)
    |> Enum.find(&(product_id in List.wrap(&1.provider_product_ids[provider])))
  end

  @doc """
  `scopes` sorted and without repeats: the one form of a place, whatever order the app
  sends its ids in. Plans are saved this way (`UdinBilling.Changes.NormalizeScopes`).
  """
  @spec normalize_scopes([String.t()] | nil) :: [String.t()]
  def normalize_scopes(nil), do: []
  def normalize_scopes(scopes), do: scopes |> Enum.uniq() |> Enum.sort()

  @doc """
  The one text form of a place: its scopes normalized (`normalize_scopes/1`) and joined
  by commas, `""` for anywhere. Unit prices, bundle counts and the dashboard's choice all
  key a place by it. Scope ids are the app's own ids (e.g. UUIDs), never with a comma.
  """
  @spec place_key([String.t()] | nil) :: String.t()
  def place_key(scopes), do: scopes |> normalize_scopes() |> Enum.join(",")

  @doc "`\"basic\"` → `\"basic-v2\"`, `\"basic-v2\"` → `\"basic-v3\"`: the code of a plan's next version."
  @spec next_version_code(String.t()) :: String.t()
  def next_version_code(code) do
    case Regex.run(~r/\A(.*)-v(\d+)\z/, code) do
      [_, base, n] -> "#{base}-v#{String.to_integer(n) + 1}"
      nil -> code <> "-v2"
    end
  end

  @doc """
  `code` when no plan has it, on sale or not, otherwise its first later version that is
  free: `"basic-v2"`, `"basic-v3"`, and so on.
  """
  @spec free_code(String.t()) :: String.t()
  def free_code(code) do
    taken? = __MODULE__ |> Ash.Query.filter(code == ^code) |> Ash.exists?(authorize?: false)
    if taken?, do: code |> next_version_code() |> free_code(), else: code
  end

  @doc "The active default (free) plan, or nil."
  @spec default_plan() :: struct() | nil
  def default_plan do
    __MODULE__ |> Ash.Query.for_read(:default_plan) |> Ash.read_one!(authorize?: false)
  end
end
