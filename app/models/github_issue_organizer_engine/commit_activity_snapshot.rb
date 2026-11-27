module GithubIssueOrganizerEngine
  # The most recent manual refresh of weekly commit totals. Only the latest snapshot is kept.
  class CommitActivitySnapshot < ApplicationRecord
    validates :captured_at, presence: true

    def self.latest
      order(captured_at: :desc, id: :desc).first
    end

    def self.replace!(attributes)
      transaction do
        snapshot = create!(attributes)
        where.not(id: snapshot.id).delete_all
        snapshot
      end
    end
  end
end
