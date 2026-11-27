require_relative "../../test_helper"
require_relative "../../../app/services/github_issue_organizer_engine/commit_activity_chart"

module GithubIssueOrganizerEngine
  class CommitActivityChartTest < Minitest::Test
    Snapshot = Struct.new(:captured_at, :developer_ids, :weeks, keyword_init: true)

    def row(week, developer_id, repository, commits, additions = 0, deletions = 0)
      { "week" => week, "developer_id" => developer_id, "repository" => repository,
        "commits" => commits, "additions" => additions, "deletions" => deletions }
    end

    def snapshot(weeks, developer_ids: ["alice", "bob", "carol"])
      Snapshot.new(captured_at: Time.utc(2026, 11, 27, 12), developer_ids: developer_ids, weeks: weeks)
    end

    def test_stacks_weeks_ending_with_the_refresh_week_and_ignores_older_rows
      chart = CommitActivityChart.new(weeks: "13", snapshot: snapshot([
        row("2026-11-22", "alice", "example/one", 3, 10, 4),
        row("2026-11-22", "bob", "example/two", 5),
        row("2026-11-15", "alice", "example/two", 1),
        row("2025-01-05", "carol", "example/one", 99)
      ])).call

      assert_equal 13, chart.weeks.size
      assert_equal Date.new(2026, 11, 22), chart.weeks.last
      assert_equal %w[bob alice], chart.series.map(&:label)
      assert_equal [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 8], chart.totals
      assert_equal 8, chart.maximum
      assert_equal [9, 10, 4], [chart.commits, chart.additions, chart.deletions]
      assert_equal ["carol"], chart.inactive_developer_ids
    end

    def test_keeps_account_split_for_developers_with_combined_accounts
      snap = snapshot([
        row("2026-11-22", "persada21", "example/one", 2).merge("account" => "persada21"),
        row("2026-11-22", "persada21", "example/two", 3).merge("account" => "Ersad-Sersada"),
        row("2026-11-15", "persada21", "example/one", 4).merge("account" => "Ersad-Sersada"),
        row("2026-11-22", "bob", "example/one", 1).merge("account" => "bob"),
        row("2026-11-22", "carol", "example/one", 1)
      ])

      chart = CommitActivityChart.new(snapshot: snap).call
      persada = chart.series.find { |entry| entry.label == "persada21" }

      assert_equal 9, persada.total
      assert_equal({ "Ersad-Sersada" => 7, "persada21" => 2 }, persada.account_totals)
      assert_equal [ 4, 3 ], persada.account_counts.to_h.fetch("Ersad-Sersada").last(2)
      assert_nil chart.series.find { |entry| entry.label == "bob" }.account_counts
      assert_nil chart.series.find { |entry| entry.label == "carol" }.account_counts
      assert CommitActivityChart.new(group: "repository", snapshot: snap).call.series.all? { |entry| entry.account_counts.nil? }
    end

    def test_hidden_series_are_left_out_of_the_chart_and_totals_but_listed
      snap = snapshot([
        row("2026-11-22", "alice", "example/one", 3, 10, 4),
        row("2026-11-22", "bob", "example/two", 5, 1, 1),
        row("2025-01-05", "carol", "example/one", 99)
      ])

      chart = CommitActivityChart.new(snapshot: snap, weeks: "13", hidden: [ "BOB", "carol", "nobody", "" ]).call

      assert_equal %w[alice], chart.series.map(&:label)
      assert_equal [ 3, 10, 4 ], [ chart.commits, chart.additions, chart.deletions ]
      assert_equal 3, chart.maximum
      assert_equal %w[bob carol], chart.hidden
      assert_equal [ [ "bob", 5 ], [ "carol", 0 ] ], chart.hidden_series.map { |entry| [ entry.label, entry.total ] }
      assert_equal [ "carol" ], chart.inactive_developer_ids, "hiding does not mark a developer inactive"

      by_repository = CommitActivityChart.new(snapshot: snap, group: "repository", weeks: "13", hidden: [ "example/one" ]).call
      assert_equal %w[example/two], by_repository.series.map(&:label)
      assert_equal %w[example/one], by_repository.hidden
    end

    def test_groups_by_repository_and_measures_lines_changed
      chart = CommitActivityChart.new(group: "repository", metric: "lines", snapshot: snapshot([
        row("2026-11-22", "alice", "example/one", 3, 10, 4),
        row("2026-11-22", "bob", "example/one", 1, 1, 1),
        row("2026-11-22", "bob", "example/two", 5, 100, 0)
      ])).call

      assert_equal 52, chart.weeks.size
      assert_equal [["example/two", 100], ["example/one", 16]], chart.series.map { |entry| [entry.label, entry.total] }
    end

    def test_folds_small_series_into_others_and_normalizes_unknown_options
      ids = (1..12).map { |number| "dev#{number}" }
      chart = CommitActivityChart.new(group: "x", metric: "y", weeks: "abc", style: "z", snapshot: snapshot(
        ids.each_with_index.map { |id, index| row("2026-11-22", id, "example/one", 20 - index) }, developer_ids: ids
      )).call

      assert_equal ["developer", "commits", 52, "bars"], [chart.group, chart.metric, chart.weeks.size, chart.style]
      assert_equal CommitActivityChart::MAX_SERIES, chart.series.size
      assert_equal "Others (4)", chart.series.last.label
      assert_equal 12 + 11 + 10 + 9, chart.series.last.total
    end

    def test_accepts_any_number_of_weeks_up_to_the_maximum
      assert_equal 7, CommitActivityChart.new(weeks: "7", snapshot: snapshot([])).call.weeks.size
      assert_equal 520, CommitActivityChart.new(weeks: "520", snapshot: snapshot([])).call.weeks.size
      assert_equal 52, CommitActivityChart.new(weeks: "521", snapshot: snapshot([])).call.weeks.size
      assert_equal 52, CommitActivityChart.new(weeks: "0", snapshot: snapshot([])).call.weeks.size
    end

    def test_start_date_moves_back_to_sunday_and_shows_the_requested_weeks
      rows = [row("2026-11-01", "alice", "example/one", 2), row("2026-10-25", "alice", "example/one", 9),
        row("2026-11-15", "alice", "example/one", 4)]
      chart = CommitActivityChart.new(weeks: "2", from: "2026-11-04", snapshot: snapshot(rows)).call

      assert chart.fixed_start
      assert chart.rounded
      refute chart.truncated
      assert_equal [Date.new(2026, 11, 1), Date.new(2026, 11, 8)], chart.weeks
      assert_equal [Date.new(2026, 11, 1), Date.new(2026, 11, 14)], [chart.from, chart.to]
      assert_equal 2, chart.commits
    end

    def test_sunday_start_is_not_rounded
      chart = CommitActivityChart.new(weeks: "1", from: "2026-11-01", snapshot: snapshot([])).call
      assert_equal [Date.new(2026, 11, 1)], chart.weeks
      refute chart.rounded
    end

    def test_period_stops_at_the_refresh_week
      chart = CommitActivityChart.new(weeks: "10", from: "2026-11-15", snapshot: snapshot([])).call
      assert_equal [Date.new(2026, 11, 15), Date.new(2026, 11, 22)], chart.weeks
      assert chart.truncated
      assert_equal 10, chart.requested_weeks

      future = CommitActivityChart.new(weeks: "3", from: "2027-02-01", snapshot: snapshot([])).call
      assert_equal [Date.new(2026, 11, 22)], future.weeks
    end

    def test_without_a_valid_start_the_period_ends_with_the_refresh_week
      chart = CommitActivityChart.new(weeks: "13", from: "nonsense", snapshot: snapshot([])).call
      refute chart.fixed_start
      refute chart.rounded
      assert_equal [13, Date.new(2026, 11, 22)], [chart.weeks.size, chart.weeks.last]
    end
  end
end
