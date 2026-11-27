class AddCommitActivityAndDeveloperOptionsToGithubIssueOrganizerEngine < ActiveRecord::Migration[7.2]
  def change
    create_table :github_issue_organizer_engine_commit_activity_snapshots do |t|
      t.datetime :captured_at, null: false
      t.jsonb :repositories, null: false, default: []
      t.jsonb :developer_ids, null: false, default: []
      t.jsonb :pending_repositories, null: false, default: []
      t.jsonb :weeks, null: false, default: []
      t.timestamps
    end
    add_index :github_issue_organizer_engine_commit_activity_snapshots, :captured_at,
      name: "idx_gio_commit_activity_snapshots_captured_at"

    # Developers who appear on timelines but only receive manually assigned issues.
    add_column :github_issue_organizer_engine_settings, :manual_only_developer_ids, :jsonb, null: false, default: []
    add_column :github_issue_organizer_engine_timelines, :manual_only_developer_ids, :jsonb, null: false, default: []

    # Extra GitHub accounts per developer, as { primary_id => [alias, ...] }.
    add_column :github_issue_organizer_engine_settings, :developer_aliases, :jsonb, null: false, default: {}
    add_column :github_issue_organizer_engine_timelines, :developer_aliases, :jsonb, null: false, default: {}
  end
end
