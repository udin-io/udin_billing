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

  @doc "One place whose ids come in the other order (return direction first)."
  @spec reversed() :: [UdinBilling.Config.scope_option()]
  def reversed, do: [%{label: "North line", scopes: ["north-back", "north"]}]

  @doc "The north line before it got its return direction."
  @spec one_way() :: [UdinBilling.Config.scope_option()]
  def one_way do
    [%{label: "North line", scopes: ["north"]}, %{label: "South line", scopes: ["south"]}]
  end

  @doc "A broken hook: answers something that isn't a list of options."
  @spec broken() :: atom()
  def broken, do: :not_a_list
end
