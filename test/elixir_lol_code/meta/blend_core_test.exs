defmodule ElixirLolCode.Meta.Blend.CoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Meta.Blend.Core
  alias ElixirLolCode.Meta.Blended

  describe "win_rate/5" do
    test "few own games: the meta value dominates" do
      # 3 von 3 Siegen gegen Meta 47 %: (3·100 + 20·47) / 23 = 53.9
      assert %Blended{value: 53.9, own: 100.0, own_games: 3, meta: 47.0, meta_games: 900} =
               blended = Core.win_rate(3, 3, 47.0, 900)

      assert blended.own_weight == 0.13
    end

    test "many own games: own data dominates" do
      # 38 von 62 (61,3 %) gegen Meta 48 %: (3800 + 960) / 82 = 58.0
      assert %Blended{value: 58.0, own: 61.3, own_weight: 0.76} =
               Core.win_rate(38, 62, 48.0, 1234)
    end

    test "without meta the own value is unchanged" do
      assert %Blended{value: 66.7, own: 66.7, meta: nil, own_weight: 1.0} =
               Core.win_rate(2, 3, nil, 0)
    end

    test "without own games the meta value" do
      assert %Blended{value: 51.2, own: nil, own_games: 0, own_weight: +0.0} =
               Core.win_rate(0, 0, 51.2, 300)
    end

    test "without both nil" do
      assert %Blended{value: nil} = Core.win_rate(0, 0, nil, 0)
    end

    test "k is configurable" do
      assert Core.win_rate(1, 1, 50.0, 100, k: 1).value == 75.0
      assert Core.k() == 20
    end
  end

  describe "mean/5" do
    test "weighted by game count with k" do
      # (−300 · 10 + 20 · 120) / 30 = −20
      assert %Blended{value: -20.0, own: -300.0, meta: 120.0, own_games: 10} =
               Core.mean(-300, 10, 120, 500)
    end

    test "edge cases" do
      assert Core.mean(nil, 5, 80.0, 100).value == 80.0
      assert Core.mean(nil, 5, 80.0, 100).own_games == 0
      assert Core.mean(-12.5, 4, nil, 0).value == -12.5
      assert Core.mean(nil, 0, nil, 0).value == nil
    end
  end
end
