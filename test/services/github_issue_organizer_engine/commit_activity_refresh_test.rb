require_relative "../../test_helper"
require_relative "../../../app/services/github_issue_organizer_engine/commit_activity_refresh"

module GithubIssueOrganizerEngine
  class CommitActivityRefreshTest < Minitest::Test
    WEEK = { "week" => "2026-11-22", "commits" => 2, "additions" => 5, "deletions" => 1 }.freeze

    def test_matches_developers_by_login_or_id_and_retries_only_pending_repositories
      responses = {
        "example/one" => [nil, [
          { "login" => "Alice", "id" => "1", "weeks" => [WEEK] },
          { "login" => "outsider", "id" => "9", "weeks" => [WEEK] }
        ]],
        "example/two" => [[{ "login" => "someone", "id" => "42", "weeks" => [WEEK] }]]
      }
      calls = []
      client = Object.new
      client.define_singleton_method(:contributor_stats) { |repository| calls << repository; responses.fetch(repository).shift }
      sleeps = []

      result = CommitActivityRefresh.new(client: client, repositories: ["example/one", "example/two"],
        developer_ids: ["alice", "42"], sleeper: ->(seconds) { sleeps << seconds }, now: Time.utc(2026, 11, 27)).call

      assert_equal ["example/one", "example/two", "example/one"], calls
      assert_equal [2], sleeps
      assert_empty result.fetch(:pending_repositories)
      assert_equal [["example/one", "alice"], ["example/two", "42"]],
        result.fetch(:weeks).map { |row| [row.fetch("repository"), row.fetch("developer_id")] }
    end

    def test_still_pending_repositories_keep_previous_rows_for_current_developers
      client = Object.new
      client.define_singleton_method(:contributor_stats) { |_| nil }
      previous = Struct.new(:weeks).new([
        WEEK.merge("repository" => "example/one", "developer_id" => "alice"),
        WEEK.merge("repository" => "example/one", "developer_id" => "removed"),
        WEEK.merge("repository" => "example/old", "developer_id" => "alice")
      ])

      result = CommitActivityRefresh.new(client: client, repositories: ["example/one"], developer_ids: ["alice"],
        previous: previous, rounds: 3, sleeper: ->(_) {}).call

      assert_equal ["example/one"], result.fetch(:pending_repositories)
      assert_equal [WEEK.merge("repository" => "example/one", "developer_id" => "alice")], result.fetch(:weeks)
    end

    def test_combines_alias_accounts_under_the_primary_developer_id
      client = Object.new
      client.define_singleton_method(:contributor_stats) do |_|
        [
          { "login" => "persada21", "id" => "1", "weeks" => [WEEK] },
          { "login" => "Ersad-Sersada", "id" => "2", "weeks" => [WEEK.merge("commits" => 3, "additions" => 10, "deletions" => 0)] }
        ]
      end

      result = CommitActivityRefresh.new(client: client, repositories: ["example/one"], developer_ids: ["persada21"],
        developer_aliases: { "persada21" => ["ersad-sersada"] }, sleeper: ->(_) {}).call

      assert_equal ["persada21"], result.fetch(:developer_ids)
      assert_equal [["persada21", "persada21", 2], ["persada21", "Ersad-Sersada", 3]],
        result.fetch(:weeks).map { |row| row.values_at("developer_id", "account", "commits") }
    end

    def test_requires_repositories_and_developers
      assert_raises(ArgumentError) { CommitActivityRefresh.new(client: nil, repositories: [], developer_ids: ["a"]).call }
      assert_raises(ArgumentError) { CommitActivityRefresh.new(client: nil, repositories: ["a/b"], developer_ids: []).call }
    end
  end
end
