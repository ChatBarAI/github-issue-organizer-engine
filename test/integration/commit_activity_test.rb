ENV["RAILS_ENV"] ||= "test"
require_relative "../dummy/config/environment"
require "rails/test_help"
require "active_record" # the snapshot model is stubbed; no database is needed
require "minitest/mock"

class CommitActivityTest < ActionDispatch::IntegrationTest
  Snapshot = Struct.new(:captured_at, :repositories, :developer_ids, :pending_repositories, :weeks, keyword_init: true)

  setup do
    @snapshot = Snapshot.new(captured_at: Time.utc(2026, 11, 27, 12), repositories: ["example/one", "example/two"],
      developer_ids: ["alice", "bob"], pending_repositories: [], weeks: [
        { "week" => "2026-11-22", "developer_id" => "alice", "repository" => "example/one", "commits" => 3, "additions" => 10, "deletions" => 2 },
        { "week" => "2026-11-15", "developer_id" => "alice", "repository" => "example/two", "commits" => 1, "additions" => 1, "deletions" => 0 }
      ])
    @client = Object.new
    @client.define_singleton_method(:contributor_stats) do |repository|
      [{ "login" => "Bob", "id" => "2", "weeks" => [{ "week" => "2026-11-22", "commits" => 4, "additions" => 8, "deletions" => 1 }] }]
    end
    @saved = nil
  end

  test "empty state invites a refresh without contacting GitHub" do
    @client.define_singleton_method(:contributor_stats) { |_| raise "Must not fetch" }
    with_activity(latest: nil) { get "/admin/github-issues/activity" }
    assert_response :success
    assert_select "h2", text: "No commit data yet"
    assert_select "h1[title^='Weekly commits by the developers in Settings']", text: "Commit activity"
    assert_select "form[action='/admin/github-issues/activity/refresh'] button", text: "Refresh"
  end

  test "renders stacked weekly bars, totals and inactive developers" do
    with_activity { get "/admin/github-issues/activity", params: { weeks: "13" } }
    assert_response :success, request.env["action_dispatch.exception"]&.full_message
    assert_select "svg.tif-commit-activity-chart rect[data-commit-series='alice']", count: 2
    assert_select ".tif-commit-activity-totals dd", text: "4"
    assert_select ".tif-commit-activity-controls a", text: /weeks/, count: 0
    assert_select "input#commit-activity-weeks[value='13']"
    assert_select "input#commit-activity-from:not([value]):not([required])"
    assert_select "a.tif-commit-activity-latest", count: 0
    assert_select ".tif-commit-activity-controls a[href*='group=repository'][href*='weeks=13']:not([href*='from='])", text: "Repository"
    assert_select "form[action*='weeks=13']"
    assert_select "p", text: /No commits found in this period for bob/
  end

  test "shows the account split for a developer with combined GitHub accounts on hover" do
    @snapshot.weeks.each { |row| row["account"] = "alice" }
    @snapshot.weeks << { "week" => "2026-11-22", "developer_id" => "alice", "account" => "alice-work",
      "repository" => "example/two", "commits" => 2 }
    with_activity { get "/admin/github-issues/activity", params: { weeks: "13" } }
    assert_response :success, request.env["action_dispatch.exception"]&.full_message
    assert_select ".tif-commit-activity-legend .tif-commit-activity-split[title='alice: 4 · alice-work: 2']", text: /alice/
    assert_select "svg.tif-commit-activity-chart rect[data-commit-series='alice'] title", text: /alice: 3 · alice-work: 2/

    with_activity { get "/admin/github-issues/activity", params: { style: "pie", weeks: "13" } }
    assert_select ".tif-commit-activity-pie-legend .tif-commit-activity-split[title='alice: 4 · alice-work: 2']"
  end

  test "legend names toggle series and the hidden list is kept by the other controls" do
    @snapshot.weeks << { "week" => "2026-11-22", "developer_id" => "bob", "repository" => "example/one", "commits" => 4 }
    with_activity { get "/admin/github-issues/activity", params: { weeks: "13", hidden: ["bob"] } }
    assert_response :success, request.env["action_dispatch.exception"]&.full_message
    assert_select "svg.tif-commit-activity-chart rect[data-commit-series='bob']", count: 0
    assert_select ".tif-commit-activity-totals dd", text: "4"
    assert_select ".tif-commit-activity-legend a.tif-commit-activity-toggle[title='Hide alice in the chart'][href*='hidden%5B%5D=alice'][href*='hidden%5B%5D=bob']"
    assert_select ".tif-commit-activity-legend li.is-hidden a[title='Show bob in the chart']:not([href*='hidden'])"
    assert_select "form.tif-commit-activity-period-form input[type=hidden][name='hidden[]'][value='bob']"
    assert_select ".tif-commit-activity-controls a[href*='style=pie'][href*='hidden%5B%5D=bob']", text: "Pie"
    assert_select ".tif-commit-activity-controls a[href*='group=repository']:not([href*='hidden'])", text: "Repository"
    assert_select "form[action*='refresh'][action*='hidden%5B%5D=bob']"

    with_activity { get "/admin/github-issues/activity", params: { weeks: "13", hidden: ["alice", "bob"] } }
    assert_select "p", text: /Everything in this period is hidden/
    assert_select ".tif-commit-activity-legend li.is-hidden", count: 2

    with_activity { get "/admin/github-issues/activity", params: { style: "pie", weeks: "13", hidden: ["bob"] } }
    assert_select ".tif-commit-activity-pie-legend tr.is-hidden a[title='Show bob in the chart']"
    assert_select ".tif-commit-activity-pie-legend tbody tr:not(.is-hidden) a[title='Hide alice in the chart']"
  end

  test "pie chart shows each share and keeps the style in links and refresh" do
    @snapshot.weeks << { "week" => "2026-11-22", "developer_id" => "bob", "repository" => "example/one", "commits" => 4 }
    with_activity { get "/admin/github-issues/activity", params: { style: "pie", weeks: "13" } }
    assert_response :success, request.env["action_dispatch.exception"]&.full_message
    assert_select "svg.tif-commit-activity-pie-chart path[data-commit-series]", count: 2
    assert_select "svg.tif-commit-activity-chart", count: 0
    assert_select ".tif-commit-activity-pie-legend tbody tr", count: 2
    assert_select ".tif-commit-activity-pie-legend td", text: "50.0%", count: 2
    assert_select ".tif-commit-activity-controls a[aria-current='true']", text: "Pie"
    assert_select ".tif-commit-activity-controls a[href*='style=pie']", text: "Repository"
    assert_select "form[action*='style=pie']"
  end

  test "pie chart with a single series draws a full circle" do
    with_activity { get "/admin/github-issues/activity", params: { style: "pie" } }
    assert_response :success
    assert_select "svg.tif-commit-activity-pie-chart circle[data-commit-series='alice']", count: 1
    assert_select ".tif-commit-activity-pie-legend td", text: "100.0%"
  end

  test "start date shows the adjusted period, keeps it in links and offers the latest weeks" do
    with_activity { get "/admin/github-issues/activity", params: { from: "2026-11-18", weeks: "4", style: "pie" } }
    assert_response :success, request.env["action_dispatch.exception"]&.full_message
    assert_select ".tif-commit-activity-showing strong", text: "15 Nov – 28 Nov 2026"
    assert_select ".tif-commit-activity-summary .tif-commit-activity-showing strong", text: "15 Nov – 28 Nov 2026"
    assert_select ".tif-commit-activity-period-notes", text: /moves back to Sunday.*Only 2 weeks of data exist/m
    assert_select "input#commit-activity-from[value='2026-11-15']"
    assert_select "input#commit-activity-weeks[value='4']"
    assert_select ".tif-commit-activity-controls a[href*='from=2026-11-15'][href*='weeks=4']", text: "Repository"
    assert_select "a.tif-commit-activity-latest[href*='weeks=4']:not([href*='from='])", text: "Latest 4 weeks"
    assert_select "form.tif-commit-activity-period-form input[type=hidden][name=style][value=pie]", count: 1
    assert_select "form[action*='from=2026-11-15']"
  end

  test "refresh stores a new snapshot and keeps the current view options" do
    with_activity do
      post "/admin/github-issues/activity/refresh", params: { group: "repository", weeks: "26", from: "2026-06-01" }
    end
    assert_redirected_to "/admin/github-issues/activity?from=2026-06-01&group=repository&weeks=26"
    assert_equal "Commit activity refreshed.", flash[:notice]
    assert_equal ["bob"], @saved.fetch(:weeks).map { |row| row.fetch("developer_id") }.uniq
    assert_equal ["example/one", "example/two"], @saved.fetch(:weeks).map { |row| row.fetch("repository") }
  end

  test "refresh failure keeps the previous snapshot" do
    @client.define_singleton_method(:contributor_stats) do |_|
      raise GithubIssueOrganizerEngine::Github::Client::RateLimitError, "Rate limit reached"
    end
    with_activity { post "/admin/github-issues/activity/refresh" }
    assert_redirected_to "/admin/github-issues/activity"
    assert_nil @saved
    assert_equal "Rate limit reached", flash[:alert]
  end

  private

  def with_activity(latest: @snapshot)
    test = self
    replace = ->(attributes) { test.instance_variable_set(:@saved, attributes) }
    setting = Struct.new(:repositories, :developer_ids).new(["example/one", "example/two"], ["alice", "bob"])
    model = GithubIssueOrganizerEngine::CommitActivitySnapshot
    model.stub(:latest, latest) do
      model.stub(:replace!, replace) do
        GithubIssueOrganizerEngine::Setting.stub(:table_exists?, true) do
          GithubIssueOrganizerEngine::Setting.stub(:current, setting) do
            GithubIssueOrganizerEngine::Github::Client.stub(:new, @client) { yield }
          end
        end
      end
    end
  end
end
