module GithubIssueOrganizerEngine
  # Resolves GitHub logins or user IDs to the primary developer ID they belong to.
  # A person can have several GitHub accounts; the first ID entered in Settings is the
  # primary one shown in pages, and the rest are aliases stored as { primary => [aliases] }.
  class DeveloperAliases
    def initialize(developer_ids, aliases = {})
      @developer_ids = Array(developer_ids).map(&:to_s)
      @aliases = (aliases || {}).to_h.transform_keys(&:to_s)
    end

    def identifiers_for(developer_id)
      key = @aliases.keys.find { |primary| primary.casecmp?(developer_id.to_s) }
      [ developer_id.to_s, *Array(key && @aliases[key]).map(&:to_s) ]
    end

    def match?(developer_id, identifier)
      return false if identifier.nil? || identifier.to_s.empty?

      identifiers_for(developer_id).any? { |candidate| candidate.casecmp?(identifier.to_s) }
    end

    def primary_for(identifier)
      @developer_ids.find { |developer_id| match?(developer_id, identifier) }
    end
  end
end
