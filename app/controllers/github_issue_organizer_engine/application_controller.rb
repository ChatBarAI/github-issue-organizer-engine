module GithubIssueOrganizerEngine
  class ApplicationController < ::ApplicationController
    before_action :authorize_host_user!

    layout -> { "github_issue_organizer_engine/application" if GithubIssueOrganizerEngine.configuration.layout }

    private

    def authorize_host_user!
      callback = GithubIssueOrganizerEngine.configuration.authorize_with
      return instance_exec(&callback) if callback

      head :forbidden
    end

    def current_host_user_id
      callback = GithubIssueOrganizerEngine.configuration.current_user_id
      instance_exec(&callback)
    end

    def current_github_identity
      return if current_host_user_id.blank?

      GithubIssueOrganizerEngine::GithubIdentity.find_by(user_id: current_host_user_id)
    end

    def github_client
      token_callback = GithubIssueOrganizerEngine.configuration.github_token
      token = instance_exec(&token_callback)
      GithubIssueOrganizerEngine::Github::Client.new(
        token: token,
        repositories: configured_repositories
      )
    end

    # Settings are loaded once per request; nil when the table is not available yet.
    def organizer_setting
      return @organizer_setting if defined?(@organizer_setting)

      @organizer_setting = (Setting.current if defined?(::ActiveRecord::Base) && Setting.table_exists?)
    rescue ::ActiveRecord::ConnectionNotEstablished
      @organizer_setting = nil
    end

    def configured_repositories
      organizer_setting ? organizer_setting.repositories : GithubIssueOrganizerEngine.configuration.repositories
    end

    def configured_developer_ids
      Array(organizer_setting&.developer_ids)
    end

    def configured_developer_aliases
      (organizer_setting.try(:developer_aliases) || {}).to_h
    end

    def configured_manual_only_developer_ids
      Array(organizer_setting.try(:manual_only_developer_ids))
    end
  end
end
