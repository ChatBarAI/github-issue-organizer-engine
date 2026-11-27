class AddPinnedStartsAtToGithubIssueOrganizerEngineTimelineItems < ActiveRecord::Migration[7.2]
  def change
    # Start time chosen by dropping an issue into an empty slot on a manual-only
    # developer's row; rescheduling keeps that issue at this time.
    add_column :github_issue_organizer_engine_timeline_items, :pinned_starts_at, :datetime
  end
end
