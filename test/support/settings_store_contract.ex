defmodule ElixirLolCode.SettingsStoreContract do
  @moduledoc """
  Gemeinsame Vertragstests für alle `ElixirLolCode.Ports.SettingsStore`-Adapter.

      use ElixirLolCode.SettingsStoreContract, store: ElixirLolCode.Adapters.SettingsStoreEcto

  Das nutzende Testmodul ist für den sauberen Ausgangszustand zuständig
  (Ecto-Sandbox bzw. `SettingsStoreMemory.reset/0` im `setup`).
  """

  defmacro __using__(opts) do
    store = Keyword.fetch!(opts, :store)

    quote do
      @store unquote(store)

      describe "SettingsStore contract (#{inspect(unquote(store))})" do
        test "unknown keys are nil" do
          assert @store.get("log_categories") == nil
        end

        test "stores and returns a map with string keys" do
          assert :ok = @store.put("log_categories", %{"sql" => true, "http" => false})
          assert @store.get("log_categories") == %{"sql" => true, "http" => false}
        end

        test "atom keys come back as strings (JSON)" do
          assert :ok = @store.put("k", %{sql: true, nested: %{a: [1, "x"]}})
          assert @store.get("k") == %{"sql" => true, "nested" => %{"a" => [1, "x"]}}
        end

        test "put replaces the whole value, keys are independent" do
          assert :ok = @store.put("a", %{"x" => 1, "y" => 2})
          assert :ok = @store.put("b", %{"z" => 3})
          assert :ok = @store.put("a", %{"x" => 9})

          assert @store.get("a") == %{"x" => 9}
          assert @store.get("b") == %{"z" => 3}
        end
      end
    end
  end
end
