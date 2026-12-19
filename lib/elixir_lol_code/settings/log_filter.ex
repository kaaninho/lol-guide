defmodule ElixirLolCode.Settings.LogFilter do
  @moduledoc """
  Primärer Filter für Erlangs `:logger` (Teil der Shell `ElixirLolCode.Settings`).

  Der Zustand der Schalter liegt in `:persistent_term` (selten geändert, sehr schnell
  gelesen) – der Filter fragt nie die Datenbank. Die Entscheidung trifft
  `ElixirLolCode.Settings.LogCore.keep?/3`.

  Wichtig: Der primäre Logger-Level muss niedrig genug sein (in dev `:debug`, der
  Elixir-Standard), sonst kommen Debug-Ereignisse gar nicht erst beim Filter an.
  """

  alias ElixirLolCode.Settings.LogCore

  @filter_id :riftledger_log_categories
  @term_key {__MODULE__, :enabled}

  @doc "Aktuellen Zustand der Schalter setzen (wirkt sofort)."
  @spec put_enabled(LogCore.enabled()) :: :ok
  def put_enabled(enabled) do
    if :persistent_term.get(@term_key, nil) != enabled do
      :persistent_term.put(@term_key, enabled)
    end

    :ok
  end

  @doc "Aktueller Zustand der Schalter (ohne gesetzten Zustand: Standard)."
  @spec enabled() :: LogCore.enabled()
  def enabled, do: :persistent_term.get(@term_key, LogCore.defaults())

  @doc "Filter bei `:logger` anmelden (idempotent)."
  @spec install() :: :ok
  def install do
    if installed?() do
      :ok
    else
      case :logger.add_primary_filter(@filter_id, {&__MODULE__.filter/2, nil}) do
        :ok -> :ok
        {:error, {:already_exist, _}} -> :ok
      end
    end
  end

  @doc "Filter wieder abmelden (idempotent)."
  @spec uninstall() :: :ok
  def uninstall do
    _ = :logger.remove_primary_filter(@filter_id)
    :ok
  end

  @doc "Ist der Filter bei `:logger` angemeldet?"
  @spec installed?() :: boolean()
  def installed? do
    %{filters: filters} = :logger.get_primary_config()
    List.keymember?(filters, @filter_id, 0)
  end

  @doc """
  Filterfunktion für `:logger`: `:stop` verwirft das Ereignis, `:ignore` lässt es
  (für weitere Filter/Handler) durch.
  """
  @spec filter(:logger.log_event(), term()) :: :stop | :ignore
  def filter(%{level: level, meta: meta}, _extra) do
    if LogCore.keep?(level, meta, enabled()), do: :ignore, else: :stop
  end

  def filter(_event, _extra), do: :ignore
end
