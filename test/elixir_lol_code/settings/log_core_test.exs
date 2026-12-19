defmodule ElixirLolCode.Settings.LogCoreTest do
  use ExUnit.Case, async: true

  alias ElixirLolCode.Settings.LogCore

  # Realistische Metadaten, wie sie Elixirs Logger-Makros bzw. :logger mitgeben.
  defp meta(module, fun \\ :log, arity \\ 4),
    do: %{mfa: {module, fun, arity}, domain: [:elixir], file: ~c"x.ex", line: 1}

  describe "category/1" do
    test "Ecto queries are :sql" do
      assert LogCore.category(meta(Ecto.Adapters.SQL)) == :sql
      assert LogCore.category(meta(DBConnection.Connection)) == :sql
      assert LogCore.category(meta(Exqlite.Connection)) == :sql
    end

    test "Phoenix request logs and live reload are :http" do
      assert LogCore.category(meta(Phoenix.Logger, :phoenix_endpoint_stop, 4)) == :http
      assert LogCore.category(meta(Phoenix.LiveReloader.Channel)) == :http
      assert LogCore.category(meta(Phoenix.CodeReloader.Server)) == :http
      assert LogCore.category(meta(Plug.Static)) == :http
      assert LogCore.category(meta(Bandit.Pipeline)) == :http
    end

    test "LiveView events are :live_view" do
      assert LogCore.category(meta(Phoenix.LiveView.Logger, :lv_mount_start, 4)) == :live_view
    end

    test "Riot adapter, rate limiter and HTTP clients are :riot" do
      assert LogCore.category(meta(ElixirLolCode.Adapters.RiotHttp, :log_request, 4)) == :riot
      assert LogCore.category(meta(ElixirLolCode.Adapters.RiotRateLimited)) == :riot
      assert LogCore.category(meta(ElixirLolCode.RateLimiter)) == :riot
      assert LogCore.category(meta(ElixirLolCode.RateLimit.Core)) == :riot
      assert LogCore.category(meta(Req.Steps, :log_retry, 4)) == :riot
      assert LogCore.category(meta(Finch.HTTP1.Pool)) == :riot
    end

    test "own background processes are :background" do
      for module <- [
            ElixirLolCode.Sync.Runner,
            ElixirLolCode.Sync.AutoScheduler,
            ElixirLolCode.MetaCrawl.Planner,
            ElixirLolCode.MetaCrawl.Runner,
            ElixirLolCode.Meta,
            ElixirLolCode.Meta.Ingest,
            ElixirLolCode.MetaRetention,
            ElixirLolCode.MetaRetention.Worker
          ] do
        assert LogCore.category(meta(module)) == :background, inspect(module)
      end
    end

    test "segments must match exactly (MetaBoard is not Meta)" do
      assert LogCore.category(meta(ElixirLolCode.MetaBoard)) == :other
      assert LogCore.category(meta(ElixirLolCode.SyncX)) == :other
      assert LogCore.category(meta(Phoenix.LiveViewTest)) == :other
    end

    test "everything else is :other" do
      assert LogCore.category(meta(ElixirLolCode.Profiles)) == :other
      assert LogCore.category(meta(:supervisor, :report, 1)) == :other
      assert LogCore.category(%{domain: [:otp, :sasl]}) == :other
      assert LogCore.category(%{}) == :other
    end
  end

  describe "keep?/3" do
    test "warnings and errors always pass, whatever the switches" do
      off = LogCore.defaults()

      for level <- [:warning, :error, :critical, :alert, :emergency] do
        assert LogCore.keep?(level, meta(Ecto.Adapters.SQL), off)
        assert LogCore.keep?(level, meta(ElixirLolCode.MetaCrawl.Runner), off)
        assert LogCore.keep?(level, %{}, off)
      end
    end

    test "debug/info/notice only when the category is on" do
      off = LogCore.defaults()
      {:ok, sql_on} = LogCore.put(off, :sql, true)

      for level <- [:debug, :info, :notice] do
        refute LogCore.keep?(level, meta(Ecto.Adapters.SQL), off)
        assert LogCore.keep?(level, meta(Ecto.Adapters.SQL), sql_on)
        refute LogCore.keep?(level, meta(Phoenix.Logger), sql_on)
      end
    end

    test "all on lets everything through" do
      on = LogCore.all(true)
      assert LogCore.keep?(:debug, meta(Phoenix.LiveView.Logger), on)
      assert LogCore.keep?(:info, %{}, on)
    end

    test "unknown levels are treated as severe (never hidden)" do
      assert LogCore.keep?(:weird, %{}, LogCore.defaults())
    end
  end

  describe "state" do
    test "defaults: everything off, in display order" do
      assert LogCore.keys() == [:sql, :http, :live_view, :riot, :background, :other]
      assert LogCore.defaults() == Map.new(LogCore.keys(), &{&1, false})
      assert Enum.map(LogCore.categories(), & &1.key) == LogCore.keys()
    end

    test "put accepts atoms and strings, rejects unknown keys" do
      assert {:ok, %{http: true}} = LogCore.put(LogCore.defaults(), "http", true)
      assert {:ok, %{riot: true}} = LogCore.put(LogCore.defaults(), :riot, true)
      assert {:error, :unknown_category} = LogCore.put(LogCore.defaults(), "nope", true)
      assert {:error, :unknown_category} = LogCore.put(LogCore.defaults(), :nope, true)
    end

    test "from_stored fills gaps with defaults and ignores junk" do
      assert LogCore.from_stored(nil) == LogCore.defaults()
      assert LogCore.from_stored("x") == LogCore.defaults()

      stored = %{"sql" => true, "http" => "yes", "unknown" => true}
      assert LogCore.from_stored(stored) == %{LogCore.defaults() | sql: true}
    end

    test "to_stored/from_stored round-trip with string keys" do
      {:ok, enabled} = LogCore.put(LogCore.defaults(), :background, true)
      stored = LogCore.to_stored(enabled)
      assert stored["background"] == true
      assert Enum.all?(Map.keys(stored), &is_binary/1)
      assert LogCore.from_stored(stored) == enabled
    end
  end
end
