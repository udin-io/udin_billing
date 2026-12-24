defmodule UdinBilling.Validations.ScopeRequired do
  @moduledoc """
  With `config :udin_billing, scope_required: true`, a paid plan must say where its units
  can be used (`scopes`), e.g. Family-Corp, where every bundle belongs to one route.

  Checked when a plan is created, and when its scopes or type change, so a plan saved
  before the setting was turned on can still be renamed or taken off sale. The free plan
  is never limited.
  """
  use Ash.Resource.Validation

  @impl true
  def validate(changeset, _opts, _context) do
    cond do
      not UdinBilling.Config.scope_required?() -> :ok
      not checked?(changeset) -> :ok
      Ash.Changeset.get_attribute(changeset, :kind) == :free -> :ok
      Ash.Changeset.get_attribute(changeset, :scopes) not in [nil, []] -> :ok
      true -> {:error, field: :scopes, message: "choose where it can be used"}
    end
  end

  defp checked?(%{action_type: :create}), do: true

  defp checked?(changeset),
    do:
      Ash.Changeset.changing_attribute?(changeset, :scopes) or
        Ash.Changeset.changing_attribute?(changeset, :kind)
end
