defmodule UdinBilling.Allocation do
  @moduledoc """
  How a spend splits across a user's lots, decided with no database: the one rule that keeps
  a user within what their plans grant.

  `UdinBilling.Quotas` reads and locks the lots, then asks `split/2`. Keeping the rule here,
  on plain numbers, lets an app prove it for every input (ReelsChef proves it with Lynx in
  `test/reelschef/billing/plan_limit_laws_test.exs`).
  """

  @doc """
  Splits `amount` units across lots whose remaining units are `remaining`, in order: a whole
  number for a limited lot, nil for an unlimited one.

    * With an unlimited lot, the first one takes the whole amount.
    * Otherwise each lot gives what it has, in order, until the amount is met.

  Answers `{:ok, units}`, one entry per lot in the same order (0 for a lot left untouched),
  or `{:error, :insufficient_quota}` when the limited lots hold less than `amount` together.
  A limited lot never gives more than it has.
  """
  @spec split([non_neg_integer() | nil], pos_integer()) ::
          {:ok, [non_neg_integer()]} | {:error, :insufficient_quota}
  def split(remaining, amount) do
    if unlimited?(remaining),
      do: {:ok, on_unlimited(remaining, amount)},
      else: take(remaining, amount)
  end

  defp unlimited?([nil | _rest]), do: true
  defp unlimited?([_left | rest]), do: unlimited?(rest)
  defp unlimited?([]), do: false

  defp on_unlimited([nil | rest], amount), do: [amount | untouched(rest)]
  defp on_unlimited([_left | rest], amount), do: [0 | on_unlimited(rest, amount)]
  defp on_unlimited([], _amount), do: []

  defp untouched([_lot | rest]), do: [0 | untouched(rest)]
  defp untouched([]), do: []

  defp take([], 0), do: {:ok, []}
  defp take([], _needed), do: {:error, :insufficient_quota}

  defp take([left | rest], needed) do
    units = if left < needed, do: left, else: needed

    case take(rest, needed - units) do
      {:ok, taken} -> {:ok, [units | taken]}
      error -> error
    end
  end
end
