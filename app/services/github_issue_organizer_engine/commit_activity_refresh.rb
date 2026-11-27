module GithubIssueOrganizerEngine
  # Collects weekly default-branch commit totals for the configured developers across
  # the configured repositories. GitHub computes contributor statistics lazily and answers
  # 202 until they are ready, so every repository is requested once before any waiting,
  # then only the pending ones are retried. Repositories still pending after the final
  # round keep the rows from the previous snapshot.
  class CommitActivityRefresh
    ROUNDS = 4
    WAIT_SECONDS = 2

    def initialize(client:, repositories:, developer_ids:, developer_aliases: {}, previous: nil, rounds: ROUNDS,
      wait: WAIT_SECONDS, sleeper: ->(seconds) { sleep(seconds) }, now: Time.current)
      @client = client
      @repositories = Array(repositories)
      @developer_ids = Array(developer_ids)
      @aliases = DeveloperAliases.new(@developer_ids, developer_aliases)
      @previous = previous
      @rounds = rounds
      @wait = wait
      @sleeper = sleeper
      @now = now
    end

    def call
      raise ArgumentError, "Configure at least one repository in Settings" if @repositories.empty?
      raise ArgumentError, "Configure at least one developer ID in Settings" if @developer_ids.empty?

      stats = {}
      pending = @repositories.dup
      @rounds.times do |round|
        @sleeper.call(@wait) if round.positive?
        pending = pending.reject do |repository|
          contributors = @client.contributor_stats(repository)
          stats[repository] = contributors unless contributors.nil?
          !contributors.nil?
        end
        break if pending.empty?
      end

      {
        captured_at: @now,
        repositories: @repositories,
        developer_ids: @developer_ids,
        pending_repositories: pending,
        weeks: @repositories.flat_map do |repository|
          stats.key?(repository) ? rows_for(repository, stats.fetch(repository)) : previous_rows(repository)
        end
      }
    end

    private

    # Rows are kept per GitHub account so the chart can show how a developer's alias
    # accounts split their total; "developer_id" is always the primary ID.
    def rows_for(repository, contributors)
      contributors.flat_map do |contributor|
        developer_id = developer_id_for(contributor)
        next [] unless developer_id

        contributor.fetch("weeks").map do |week|
          week.merge("repository" => repository, "developer_id" => developer_id, "account" => contributor["login"])
        end
      end
    end

    def previous_rows(repository)
      return [] unless @previous

      Array(@previous.weeks).select do |row|
        row["repository"] == repository && @developer_ids.include?(row["developer_id"])
      end
    end

    def developer_id_for(contributor)
      [ contributor["login"], contributor["id"] ].compact.lazy
        .filter_map { |identifier| @aliases.primary_for(identifier) }.first
    end
  end
end
