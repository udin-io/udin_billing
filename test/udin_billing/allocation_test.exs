defmodule UdinBilling.AllocationTest do
  use ExUnit.Case, async: true

  alias UdinBilling.Allocation

  test "takes from the lots in order, each up to what it has" do
    assert Allocation.split([2, 0, 5], 4) == {:ok, [2, 0, 2]}
  end

  test "refuses when the limited lots hold less than the amount together" do
    assert Allocation.split([2, 1], 4) == {:error, :insufficient_quota}
    assert Allocation.split([], 1) == {:error, :insufficient_quota}
  end

  test "an unlimited lot takes the whole amount, wherever it sits" do
    assert Allocation.split([1, nil, 3, nil], 4) == {:ok, [0, 4, 0, 0]}
  end

  test "exactly enough is enough" do
    assert Allocation.split([1, 3], 4) == {:ok, [1, 3]}
  end
end
