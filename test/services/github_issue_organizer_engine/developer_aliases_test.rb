require_relative "../../test_helper"

module GithubIssueOrganizerEngine
  class DeveloperAliasesTest < Minitest::Test
    def setup
      @aliases = DeveloperAliases.new([ "persada21", "bob" ], { "persada21" => [ "ersad-sersada", "4242" ] })
    end

    def test_resolves_primary_and_alias_identifiers_to_the_primary_id
      assert_equal "persada21", @aliases.primary_for("PERSADA21")
      assert_equal "persada21", @aliases.primary_for("Ersad-Sersada")
      assert_equal "persada21", @aliases.primary_for(4242)
      assert_equal "bob", @aliases.primary_for("bob")
      assert_nil @aliases.primary_for("someone-else")
      assert_nil @aliases.primary_for(nil)
    end

    def test_lists_primary_first
      assert_equal [ "persada21", "ersad-sersada", "4242" ], @aliases.identifiers_for("persada21")
      assert_equal [ "bob" ], @aliases.identifiers_for("bob")
    end
  end
end
