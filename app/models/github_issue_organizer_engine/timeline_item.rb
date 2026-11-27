module GithubIssueOrganizerEngine
  class TimelineItem < ApplicationRecord
    belongs_to :timeline,
      class_name: "GithubIssueOrganizerEngine::Timeline",
      inverse_of: :items

    validates :repository, :issue_number, :title, :url, :developer_id,
      :priority, :effort_hours, :starts_on, :ends_on, :position,
      presence: true

    validates :developer_position, numericality: { only_integer: true, greater_than: 0 }

    def github_assignee_matches_developer?
      aliases = DeveloperAliases.new([ developer_id ], timeline&.try(:developer_aliases))
      [ github_assignee_id, github_assignee_login ].compact.any? do |identifier|
        aliases.match?(developer_id, identifier)
      end
    end
  end
end
