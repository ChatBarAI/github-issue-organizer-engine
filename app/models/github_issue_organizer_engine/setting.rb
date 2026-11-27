module GithubIssueOrganizerEngine
  class Setting < ApplicationRecord
    REPOSITORY_FORMAT = %r{\A[a-z\d_.-]+/[a-z\d_.-]+\z}i

    before_validation :normalize_values

    validate :repositories_are_present
    validate :repositories_use_full_names
    validate :developer_ids_are_present
    validate :developer_ids_are_limited
    validate :some_developers_are_assigned_automatically
    validate :developer_identifiers_are_unique

    def self.current
      first_or_initialize(
        repositories: GithubIssueOrganizerEngine.configuration.repositories,
        developer_ids: [],
        manual_only_developer_ids: [],
        developer_aliases: {}
      )
    end

    def self.normalize_list(value)
      seen = {}
      Array(value).filter_map do |item|
        name = item.to_s.strip
        key = name.downcase
        next if name.empty? || seen[key]

        seen[key] = true
        name
      end
    end

    def self.normalize_repository_names(value)
      normalize_list(value)
    end

    def self.normalize_developer_ids(value)
      normalize_list(value)
    end

    # One person per line. Extra comma-separated IDs on a line are aliases (other GitHub
    # accounts for the same person); the first ID is the primary one shown in pages.
    def self.parse_people(value)
      value.to_s.split(/\r?\n/).filter_map do |line|
        ids = normalize_list(line.split(","))
        ids unless ids.empty?
      end
    end

    def repositories_text
      Array(repositories).join("\n")
    end

    def repositories_text=(value)
      self.repositories = self.class.normalize_repository_names(
        value.to_s.split(/[\r\n,]+/)
      )
    end

    # Developers who receive issues automatically; manual-only developers are
    # edited through their own field but are still stored in developer_ids.
    def developer_ids_text
      people_text(Array(developer_ids) - Array(manual_only_developer_ids))
    end

    def developer_ids_text=(value)
      people = self.class.parse_people(value)
      self.developer_ids = self.class.normalize_developer_ids(people.map(&:first))
      merge_aliases(people)
    end

    def manual_only_developer_ids_text
      people_text(manual_only_developer_ids)
    end

    def manual_only_developer_ids_text=(value)
      people = self.class.parse_people(value)
      self.manual_only_developer_ids = self.class.normalize_developer_ids(people.map(&:first))
      merge_aliases(people)
    end

    private

    def normalize_values
      self.repositories = self.class.normalize_repository_names(repositories)
      self.manual_only_developer_ids = self.class.normalize_developer_ids(manual_only_developer_ids)
      self.developer_ids = self.class.normalize_developer_ids(
        Array(developer_ids) + manual_only_developer_ids
      )
      self.manual_only_developer_ids = developer_ids.select do |developer_id|
        manual_only_developer_ids.any? { |manual_id| manual_id.casecmp?(developer_id) }
      end
      self.developer_aliases = normalized_aliases
    end

    def people_text(ids)
      lookup = DeveloperAliases.new(developer_ids, developer_aliases)
      Array(ids).map { |developer_id| lookup.identifiers_for(developer_id).join(", ") }.join("\n")
    end

    # Each text field only replaces aliases for the people it lists, so the automatic and
    # manual-only fields can be assigned in either order.
    def merge_aliases(people)
      self.developer_aliases = (developer_aliases || {}).to_h.merge(
        people.to_h { |primary, *aliases| [ primary, aliases ] }
      )
    end

    # Keeps aliases only for current developers, keyed by the stored primary ID.
    def normalized_aliases
      aliases = (developer_aliases || {}).to_h
      developer_ids.each_with_object({}) do |developer_id, result|
        key = aliases.keys.find { |primary| primary.to_s.casecmp?(developer_id) }
        values = self.class.normalize_list(Array(key && aliases[key]))
          .reject { |value| value.casecmp?(developer_id) }
        result[developer_id] = values unless values.empty?
      end
    end

    def repositories_are_present
      errors.add(:repositories, "must include at least one repository") if repositories.empty?
    end

    def repositories_use_full_names
      invalid = repositories.reject { |repository| repository.match?(REPOSITORY_FORMAT) }
      return if invalid.empty?

      errors.add(
        :repositories,
        "must use owner/repository format (invalid: #{invalid.join(', ')})"
      )
    end

    def developer_ids_are_present
      errors.add(:developer_ids, "must include at least one developer ID") if developer_ids.empty?
    end

    def some_developers_are_assigned_automatically
      return if developer_ids.empty?
      return if developer_ids.size > manual_only_developer_ids.size

      errors.add(:developer_ids, "must include at least one developer who can be assigned issues automatically")
    end

    def developer_identifiers_are_unique
      identifiers = developer_ids + developer_aliases.values.flatten
      duplicates = identifiers.group_by(&:downcase).values.select { |group| group.size > 1 }.map(&:first)
      return if duplicates.empty?

      errors.add(:developer_ids, "cannot list the same ID for more than one person (#{duplicates.join(', ')})")
    end

    def developer_ids_are_limited
      errors.add(:developer_ids, "cannot include more than 100 developer IDs") if developer_ids.size > 100
    end
  end
end
