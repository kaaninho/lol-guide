defmodule ElixirLolCode.SettingsTest do
  # Globaler SettingsStoreMemory und :persistent_term → nicht async.
  use ExUnit.Case, async: false

  alias ElixirLolCode.Adapters.SettingsStoreMemory
  alias ElixirLolCode.Settings
  alias ElixirLolCode.Settings.{LogCore, LogFilter}

  setup do
    SettingsStoreMemory.reset()
    previous = LogFilter.enabled()
    on_exit(fn -> LogFilter.put_enabled(previous) end)
    :ok
  end

  test "log_categories: defaults with labels, all off" do
    categories = Settings.log_categories()
    assert Enum.map(categories, & &1.key) == LogCore.keys()
    assert Enum.all?(categories, &(&1.enabled == false and &1.label != ""))
  end

  test "set_log_category stores the switch and applies it immediately" do
    assert :ok = Settings.set_log_category("sql", true)
    assert SettingsStoreMemory.get("log_categories")["sql"] == true
    assert LogFilter.enabled().sql == true
    assert %{enabled: true} = Enum.find(Settings.log_categories(), &(&1.key == :sql))

    assert :ok = Settings.set_log_category(:sql, false)
    assert LogFilter.enabled().sql == false
  end

  test "unknown categories are rejected" do
    assert {:error, :unknown_category} = Settings.set_log_category("nope", true)
    assert SettingsStoreMemory.get("log_categories") == nil
  end

  test "set_all_log_categories" do
    assert :ok = Settings.set_all_log_categories(true)
    assert Enum.all?(Settings.log_categories(), & &1.enabled)
    assert LogFilter.enabled() == LogCore.all(true)

    assert :ok = Settings.set_all_log_categories(false)
    assert LogFilter.enabled() == LogCore.defaults()
  end

  test "apply loads the stored state (filter stays uninstalled in test)" do
    SettingsStoreMemory.put("log_categories", %{"http" => true})
    LogFilter.put_enabled(LogCore.defaults())

    assert :ok = Settings.apply()
    assert LogFilter.enabled().http == true
    refute LogFilter.installed?()
    refute Settings.log_filter_active?()
  end
end
