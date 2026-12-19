defmodule ElixirLolCode.Adapters.SettingsStoreEctoTest do
  use ElixirLolCode.DataCase, async: false
  use ElixirLolCode.SettingsStoreContract, store: ElixirLolCode.Adapters.SettingsStoreEcto

  alias ElixirLolCode.Adapters.SettingsStoreEcto
  alias ElixirLolCode.Adapters.SettingsStoreEcto.SettingRow

  test "stores the value as JSON text" do
    assert :ok = SettingsStoreEcto.put("log_categories", %{"sql" => true})
    assert [%SettingRow{key: "log_categories", value: ~s({"sql":true})}] = Repo.all(SettingRow)
  end

  test "broken JSON reads as unset" do
    now = DateTime.utc_now()

    Repo.insert_all(SettingRow, [%{key: "x", value: "{kaputt", inserted_at: now, updated_at: now}])

    assert SettingsStoreEcto.get("x") == nil
  end
end

defmodule ElixirLolCode.Adapters.SettingsStoreMemoryContractTest do
  # Gleicher Vertrag gegen den In-Memory-Adapter: beide Adapter verhalten sich gleich.
  use ExUnit.Case, async: false
  use ElixirLolCode.SettingsStoreContract, store: ElixirLolCode.Adapters.SettingsStoreMemory

  setup do
    ElixirLolCode.Adapters.SettingsStoreMemory.reset()
    :ok
  end
end
