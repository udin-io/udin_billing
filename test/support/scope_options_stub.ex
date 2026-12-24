defmodule UdinBilling.Test.ScopeOptions do
  @moduledoc "The app side of `:scope_options` for tests: two places, one with a hint."

  @doc "Two places plans can be limited to."
  @spec places() :: [UdinBilling.Config.scope_option()]
  def places do
    [
      %{label: "North line", scopes: ["north", "north-back"], hint: "One unit costs 150"},
      %{label: "South line", scopes: ["south"]}
    ]
  end

  @doc "A broken hook: answers something that isn't a list of options."
  @spec broken() :: atom()
  def broken, do: :not_a_list
end
