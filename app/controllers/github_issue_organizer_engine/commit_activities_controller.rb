module GithubIssueOrganizerEngine
  class CommitActivitiesController < ApplicationController
    def show
      @snapshot = CommitActivitySnapshot.latest
      @chart = CommitActivityChart.new(
        snapshot: @snapshot, group: params[:group], metric: params[:metric], style: params[:style],
        weeks: params[:weeks], from: params[:from], hidden: view_params[:hidden]
      ).call if @snapshot
    end

    def refresh
      previous = CommitActivitySnapshot.latest
      attributes = CommitActivityRefresh.new(
        client: github_client,
        repositories: configured_repositories,
        developer_ids: configured_developer_ids,
        developer_aliases: configured_developer_aliases,
        previous: previous
      ).call
      CommitActivitySnapshot.replace!(attributes)

      pending = attributes.fetch(:pending_repositories)
      if pending.empty?
        redirect_to commit_activity_path(view_params), notice: "Commit activity refreshed."
      else
        redirect_to commit_activity_path(view_params),
          alert: "GitHub is still calculating statistics for #{pending.to_sentence}. " \
            "Previous data is shown for #{pending.one? ? 'it' : 'them'}; refresh again in a minute."
      end
    rescue Github::Client::Error, ActiveRecord::RecordInvalid, ArgumentError => error
      redirect_to commit_activity_path(view_params), alert: error.message
    end

    private

    def view_params
      params.permit(:style, :group, :metric, :weeks, :from, hidden: []).to_h.compact_blank
    end
  end
end
