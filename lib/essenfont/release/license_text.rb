# frozen_string_literal: true

module Essenfont
  module Release
    # LicenseText: resolves what the license pack ships for one donor —
    # its copyright notice together with the full text of the license its
    # glyphs are redistributed under.
    #
    # One resolver per license id; adding a license means adding a
    # resolver module and listing it in RESOLVERS. A donor whose license
    # has no resolver, or whose copyright notice cannot be found anywhere,
    # raises {UnresolvedError} — the release stops instead of shipping a
    # placeholder (essenfont/essenfont#65).
    module LicenseText
      # copyright — the donor's copyright notice (nameID 0, else the
      #   attribution record, else the manifest's `author`)
      # notice    — short license description (nameID 13), may be nil
      # body      — the full license text / grant statement
      # attribution — the ATTRIBUTIONS.md record the text was sourced from
      Text = Struct.new(:license, :title, :copyright, :notice, :body, :attribution,
                        keyword_init: true)

      class UnresolvedError < StandardError; end

      module_function

      # @param entry [Essenfont::Manifest::Entry]
      # @param name_records [Hash{Integer => String, nil}] donor font nameID 0 / 13
      # @param attribution [Attributions::Record, nil]
      # @param ofl_text [String, nil] SIL OFL 1.1 body (see {Ofl.license_text})
      # @return [Text]
      # @raise [UnresolvedError] when no resolver or no copyright notice exists
      def resolve(entry, name_records:, attribution:, ofl_text:)
        resolver = RESOLVERS.find { |r| r.license_ids.include?(entry.license) }
        unless resolver
          raise UnresolvedError,
                "#{entry.label}: no license text for license #{entry.license.inspect}"
        end

        resolver.resolve(entry, name_records:, attribution:, ofl_text:)
      end

      # Donor name records (nameID 0 copyright, nameID 13 license
      # description), read from the donor font when it is available.
      # path_local_only donors that are not on disk yield an empty Hash.
      # @param entry [Essenfont::Manifest::Entry]
      # @return [Hash{Integer => String}]
      def donor_name_records(entry)
        path = entry.file.to_s
        return {} unless File.exist?(path)

        name = Fontisan::FontLoader.load(path, font_index: entry.font_index,
                                               mode: Fontisan::LoadingModes::METADATA).table("name")
        return {} unless name

        { 0 => name.english_name(0), 13 => name.english_name(13) }
      rescue StandardError
        {}
      end

      # The donor's copyright notice: nameID 0 when the font carries it,
      # else the attribution record's author/source, else the manifest's
      # `author` field.
      module Copyright
        module_function

        # @param entry [Essenfont::Manifest::Entry]
        # @param font_copyright [String, nil] donor font nameID 0
        # @param attribution [Attributions::Record, nil]
        # @return [String]
        # @raise [UnresolvedError] when no source yields a notice
        def resolve(entry, font_copyright, attribution)
          [font_copyright, from_attribution(attribution), entry.author].each do |value|
            text = value.to_s.strip
            return text unless text.empty?
          end

          raise UnresolvedError,
                "#{entry.label}: no copyright notice (font has no nameID 0, " \
                "no ATTRIBUTIONS.md record and no manifest author)"
        end

        # @param attribution [Attributions::Record, nil]
        # @return [String, nil]
        def from_attribution(attribution)
          return nil unless attribution

          [attribution.author, attribution.source].compact.join(" — ")
        end
      end

      # SIL Open Font License 1.1: the repo's own LICENSE is the OFL
      # template; the donor supplies the copyright notice.
      module Ofl
        LICENSE_IDS = %w[OFL OFL-1.1].freeze
        TITLE = "SIL Open Font License 1.1"
        LICENSE_PATH = File.expand_path("../../../LICENSE", __dir__)

        module_function

        def license_ids
          LICENSE_IDS
        end

        # The SIL OFL 1.1 body, i.e. the repo's LICENSE up to (excluding)
        # essenfont's own COPYRIGHT / composite-licensing NOTICE sections.
        # @param path [String]
        # @return [String]
        # @raise [UnresolvedError] when the file is missing
        def license_text(path = LICENSE_PATH)
          raise UnresolvedError, "SIL Open Font License 1.1 text not found at #{path}" unless File.exist?(path)

          "#{File.read(path)[/\A.*?(?=^COPYRIGHT\s*$)/m].to_s.strip}\n"
        end

        def resolve(entry, name_records:, attribution:, ofl_text:)
          raise UnresolvedError, "#{entry.label}: SIL OFL 1.1 text is unavailable" if ofl_text.to_s.strip.empty?

          copyright = Copyright.resolve(entry, name_records[0], attribution)
          Text.new(license: entry.license, title: TITLE, copyright: copyright,
                   notice: name_records[13], body: ofl_text, attribution: attribution)
        end
      end

      # FSung-NC: F.G. Wang's custom non-commercial share + use grant.
      # The statement is quoted from ATTRIBUTIONS.md — the Chinese grant
      # text plus the English redistribution note — never re-typed here.
      module FsungNc
        LICENSE_IDS = %w[FSung-NC].freeze
        TITLE = "Custom non-commercial share + use grant (NOT OFL)"
        STATEMENT_FIELD = "License statement (zh)"
        LICENSE_FIELD = "License"

        module_function

        def license_ids
          LICENSE_IDS
        end

        def resolve(entry, name_records:, attribution:, **_opts)
          unless attribution
            raise UnresolvedError,
                  "#{entry.label}: no ATTRIBUTIONS.md record lists #{entry.file} " \
                  "(the FSung-NC statement is sourced from there)"
          end

          statement = attribution.fields[STATEMENT_FIELD].to_s.strip
          note = attribution.note.to_s.strip
          if statement.empty? || note.empty?
            raise UnresolvedError,
                  "#{entry.label}: ATTRIBUTIONS.md record #{attribution.family.inspect} " \
                  "lacks the #{STATEMENT_FIELD.inspect} row or the redistribution note"
          end

          copyright = Copyright.resolve(entry, name_records[0], attribution)
          Text.new(license: entry.license, title: TITLE, copyright: copyright,
                   notice: attribution.fields[LICENSE_FIELD],
                   body: "#{statement}\n\n#{note}", attribution: attribution)
        end
      end

      # License id → resolver registry. Listing a new license here is
      # all it takes to make it resolvable.
      RESOLVERS = [Ofl, FsungNc].freeze
    end
  end
end
