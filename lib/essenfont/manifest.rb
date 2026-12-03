# frozen_string_literal: true

require "yaml"

module Essenfont
  # Manifest: typed access to sources/manifest.yml.
  #
  # Single source of truth for the donor registry. Replaces the
  # YAML.safe_load + iterate pattern duplicated across 6 scripts.
  module Manifest
    autoload :Entry, "essenfont/manifest/entry"

    DEFAULT_PATH = File.expand_path("../../sources/manifest.yml", __dir__)

    # Load the manifest from a YAML file.
    #
    # @param path [String] defaults to sources/manifest.yml relative to the lib root
    # @return [Manifest::Collection]
    def self.load(path: DEFAULT_PATH)
      Collection.new(path: path)
    end

    # In-memory manifest built from a pre-parsed hash. Useful in tests.
    def self.from_hash(hash)
      Collection.new(entries: hash.fetch("donors", []).map { |h| Entry.new(h) },
                     conditions: hash["accepted_with_conditions"] || [])
    end

    class Collection
      include Enumerable

      # One `accepted_with_conditions` policy entry: a license whose
      # terms are more restrictive than OFL and survive into the output
      # (e.g. FSung-NC's no-commercial-use grant).
      Condition = Struct.new(:id, :donor, :restriction, :restriction_summary,
                             :statement, :applies_to, keyword_init: true) do
        # Human-readable summary of the condition, for attribution files.
        def restriction_note
          summary = restriction_summary.to_s.strip
          summary.empty? ? restriction.to_s.tr("-", " ") : summary
        end
      end

      def initialize(path: nil, entries: nil, conditions: nil)
        if entries
          @entries = entries
          @conditions = Array(conditions).map { |h| build_condition(h) }
        elsif path
          raise Essenfont::Otc::Errors::ManifestMissing,
                "manifest not found: #{path}" unless File.exist?(path)

          data = parse(File.read(path))
          @entries = data.fetch("donors", []).map { |h| Entry.new(h) }
          @conditions = Array(data["accepted_with_conditions"]).map { |h| build_condition(h) }
        else
          raise ArgumentError, "Manifest::Collection requires path: or entries:"
        end
        freeze
      end

      attr_reader :entries, :conditions

      def each(&)
        @entries.each(&)
      end

      def size
        @entries.size
      end

      # Donors that aren't disabled (`enabled: false` in the manifest).
      def active
        @entries.reject { |e| e.enabled == false }
      end

      # Find an entry by label (Symbol or String).
      def find(label)
        target = label.to_sym
        @entries.find { |e| e.label.to_sym == target }
      end

      # All distinct Unicode blocks declared across all entries' `covers:` lists.
      def declared_blocks
        @entries.flat_map(&:covers).uniq
      end

      # License ids declared under `accepted_with_conditions` — donors
      # carrying one of them embed extra terms that outlive the build.
      # @return [Array<String>]
      def restricted_licenses
        @conditions.map(&:id)
      end

      # Whether a donor's license carries extra conditions.
      def restricted?(entry)
        restricted_licenses.include?(entry.license)
      end

      # The policy entry for a license id, or nil.
      def condition_for(license)
        @conditions.find { |c| c.id == license }
      end

      private

      # @param attrs [Hash<String, Object>] one `accepted_with_conditions` entry
      def build_condition(attrs)
        Condition.new(
          id: attrs["id"],
          donor: attrs["donor"],
          restriction: attrs["restriction"],
          restriction_summary: attrs["restriction_summary"],
          statement: attrs["statement"],
          applies_to: Array(attrs["applies_to"]).map(&:to_s)
        )
      end

      def parse(yaml_str)
        YAML.safe_load(yaml_str)
      end
    end
  end
end
