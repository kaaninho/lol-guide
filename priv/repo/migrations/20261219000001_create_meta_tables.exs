defmodule ElixirLolCode.Repo.Migrations.CreateMetaTables do
  use Ecto.Migration

  # Meta-Daten (aggregiert, Spiele fremder Spieler) und Arbeitslisten des Meta-Crawlers.
  # Zähler sind Summen; Lesen/Summieren siehe Ports.MetaStore und Meta.Core.
  def change do
    create table(:meta_seen_matches, primary_key: false) do
      add :match_id, :string, primary_key: true
      add :patch, :string, null: false
      add :tier, :string, null: false

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:meta_seen_matches, [:patch, :tier])

    create table(:meta_champion_stats, primary_key: false) do
      add :patch, :string, primary_key: true
      add :tier, :string, primary_key: true
      add :champion, :string, primary_key: true
      add :role, :string, primary_key: true
      add :games, :integer, null: false, default: 0
      add :wins, :integer, null: false, default: 0
      add :kills, :integer, null: false, default: 0
      add :deaths, :integer, null: false, default: 0
      add :assists, :integer, null: false, default: 0
      add :physical_share, :float, null: false, default: 0.0
      add :magic_share, :float, null: false, default: 0.0
      add :true_share, :float, null: false, default: 0.0
    end

    create index(:meta_champion_stats, [:champion, :role])

    create table(:meta_matchup_stats, primary_key: false) do
      add :patch, :string, primary_key: true
      add :tier, :string, primary_key: true
      add :champion, :string, primary_key: true
      add :role, :string, primary_key: true
      add :opponent, :string, primary_key: true
      add :games, :integer, null: false, default: 0
      add :wins, :integer, null: false, default: 0
      add :timeline_games_10, :integer, null: false, default: 0
      add :timeline_games_15, :integer, null: false, default: 0
      add :gold_diff_10, :integer, null: false, default: 0
      add :gold_diff_15, :integer, null: false, default: 0
      add :cs_diff_10, :integer, null: false, default: 0
      add :cs_diff_15, :integer, null: false, default: 0
      add :xp_diff_10, :integer, null: false, default: 0
      add :xp_diff_15, :integer, null: false, default: 0
    end

    create index(:meta_matchup_stats, [:champion, :opponent])

    create table(:meta_build_stats, primary_key: false) do
      add :patch, :string, primary_key: true
      add :tier, :string, primary_key: true
      add :champion, :string, primary_key: true
      add :role, :string, primary_key: true
      add :kind, :string, primary_key: true
      # "" = gegen alle Gegner
      add :opponent, :string, primary_key: true
      add :key, :string, primary_key: true
      add :games, :integer, null: false, default: 0
      add :wins, :integer, null: false, default: 0
    end

    create index(:meta_build_stats, [:champion, :kind, :opponent])

    create table(:crawl_players, primary_key: false) do
      add :puuid, :string, primary_key: true
      add :platform, :string, null: false
      add :tier, :string, null: false
      add :division, :string
      add :main_role, :string
      add :priority, :integer, null: false, default: 50
      add :next_crawl_at, :utc_datetime_usec
      add :last_crawled_at, :utc_datetime_usec

      timestamps(type: :utc_datetime_usec)
    end

    create index(:crawl_players, [:priority, :next_crawl_at])

    create table(:crawl_matches) do
      add :match_id, :string, null: false
      add :region, :string, null: false
      add :tier, :string, null: false
      add :source_puuid, :string
      add :priority, :integer, null: false, default: 50
      add :status, :string, null: false, default: "pending"
      add :attempts, :integer, null: false, default: 0

      timestamps(type: :utc_datetime_usec)
    end

    create unique_index(:crawl_matches, [:match_id])
    create index(:crawl_matches, [:status, :priority, :id])

    create table(:crawl_state, primary_key: false) do
      add :key, :string, primary_key: true
      # JSON
      add :value, :text, null: false

      timestamps(type: :utc_datetime_usec)
    end
  end
end
