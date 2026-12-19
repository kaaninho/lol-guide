defmodule ElixirLolCode.Settings.LogFilterTest do
  # Der Filter-Zustand ist global (:persistent_term, :logger) → nicht async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias ElixirLolCode.Settings.{LogCore, LogFilter}

  require Logger

  setup do
    previous = LogFilter.enabled()
    %{level: level} = :logger.get_primary_config()

    on_exit(fn ->
      LogFilter.uninstall()
      LogFilter.put_enabled(previous)
      :logger.set_primary_config(:level, level)
    end)

    :ok
  end

  defp event(level, module),
    do: %{level: level, meta: %{mfa: {module, :f, 1}}, msg: {:string, "x"}}

  test "filter/2 stops filtered events and ignores (passes) the rest" do
    LogFilter.put_enabled(LogCore.defaults())
    assert LogFilter.filter(event(:debug, Ecto.Adapters.SQL), nil) == :stop
    assert LogFilter.filter(event(:info, Phoenix.Logger), nil) == :stop
    assert LogFilter.filter(event(:warning, Ecto.Adapters.SQL), nil) == :ignore
    assert LogFilter.filter(event(:error, Phoenix.Logger), nil) == :ignore

    LogFilter.put_enabled(LogCore.all(true))
    assert LogFilter.filter(event(:debug, Ecto.Adapters.SQL), nil) == :ignore
    assert LogFilter.filter(:not_an_event, nil) == :ignore
  end

  test "install/uninstall is idempotent" do
    refute LogFilter.installed?()
    assert :ok = LogFilter.install()
    assert :ok = LogFilter.install()
    assert LogFilter.installed?()
    assert :ok = LogFilter.uninstall()
    assert :ok = LogFilter.uninstall()
    refute LogFilter.installed?()
  end

  test "installed filter hides info of switched-off categories, never warnings" do
    :logger.set_primary_config(:level, :debug)
    LogFilter.put_enabled(LogCore.defaults())
    LogFilter.install()

    log =
      capture_log([level: :debug], fn ->
        Logger.info("sonstige-info")
        Logger.warning("sonstige-warnung")
      end)

    refute log =~ "sonstige-info"
    assert log =~ "sonstige-warnung"

    {:ok, other_on} = LogCore.put(LogCore.defaults(), :other, true)
    LogFilter.put_enabled(other_on)

    assert capture_log([level: :debug], fn -> Logger.info("jetzt-sichtbar") end) =~
             "jetzt-sichtbar"
  end
end
