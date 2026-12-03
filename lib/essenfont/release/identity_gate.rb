# frozen_string_literal: true

require "fontisan"

module Essenfont
  module Release
    # Raised by {IdentityGate.check!} when a shipped font file carries an
    # un-set or unexpected `name` table.
    class IdentityError < StandardError; end

    # IdentityGate: release-time sanity check on the `name` table of
    # every shipped font file.
    #
    # fontisan's compilers fall back to "Untitled" / "Version 0.0" when a
    # Stitcher has no fontinfo (essenfont/essenfont#63: every per-plane
    # TTF/WOFF2 shipped as "Untitled Regular"). This gate fails the
    # release before anything is uploaded:
    #
    #   - the `name` table or any of nameID 1/4/5/6 is missing;
    #   - any record still reads "Untitled", or the version is
    #     "Version 0.0";
    #   - the family (nameID 1) or version (nameID 5) drifted from
    #     Otc::Naming.
    #
    # Faces of a collection (OTC/TTC) are checked individually; WOFF and
    # WOFF2 are decoded and checked like any other face.
    module IdentityGate
      Failure = Struct.new(:path, :face_index, :description, keyword_init: true) do
        def message
          where = face_index ? " face #{face_index}:" : ""
          "#{File.basename(path)}#{where} #{description}"
        end
      end

      UNSET_NAME = /Untitled/i
      CHECKED_IDS = { 1 => "family", 4 => "full name", 5 => "version", 6 => "PostScript name" }.freeze
      FONT_GLOB = "Essenfont*.{ttf,otf,otc,ttc,woff,woff2}"

      module_function

      # @param out_dir [String] release output directory
      # @return [Array<Failure>] empty when every shipped font is named
      def check(out_dir:)
        font_files(out_dir).flat_map { |path| check_file(path) }
      end

      # @param out_dir [String] release output directory
      # @raise [IdentityError] when any shipped font has an un-set name table
      def check!(out_dir:)
        failures = check(out_dir:)
        return if failures.empty?

        raise IdentityError, "shipped font files with un-set or unexpected identity:\n" \
                             "#{failures.map { |f| "  - #{f.message}" }.join("\n")}"
      end

      # @param path [String] a TTF/OTF/OTC/TTC/WOFF/WOFF2 file
      # @return [Array<Failure>]
      def check_file(path)
        return [Failure.new(path: path, description: "file not found")] unless File.exist?(path)
        return collection_failures(path) if Fontisan::FontLoader.collection?(path)

        face_failures(path, nil)
      end

      # @param path [String]
      # @param face_index [Integer, nil] face within a collection, nil for a standalone font
      # @return [Array<Failure>]
      def face_failures(path, face_index)
        font = Fontisan::FontLoader.load(path, font_index: face_index || 0,
                                               mode: Fontisan::LoadingModes::METADATA)
        name = font.table("name")
        return [Failure.new(path: path, face_index: face_index, description: "name table missing")] unless name

        failures = []

        CHECKED_IDS.each do |id, label|
          value = name.english_name(id).to_s
          if value.strip.empty?
            failures << Failure.new(path: path, face_index: face_index,
                                    description: "nameID #{id} (#{label}) missing")
          elsif value.match?(UNSET_NAME)
            failures << Failure.new(path: path, face_index: face_index,
                                    description: "nameID #{id} (#{label}) is un-set: #{value.inspect}")
          end
        end

        expected_records.each do |id, want|
          value = name.english_name(id).to_s
          next if value.empty? || value == want

          failures << Failure.new(path: path, face_index: face_index,
                                  description: "nameID #{id} is #{value.inspect}, expected #{want.inspect}")
        end

        failures
      rescue StandardError => e
        [Failure.new(path: path, face_index: face_index,
                     description: "font load failed (#{e.class}: #{e.message})")]
      end

      # @param path [String] an OTC/TTC
      # @return [Array<Failure>]
      def collection_failures(path)
        face_count = Fontisan::Collection::Reader.open(path).face_count
        (0...face_count).flat_map { |i| face_failures(path, i) }
      end

      # @param out_dir [String]
      # @return [Array<String>] font file paths shipped in the release
      def font_files(out_dir)
        Dir.glob(File.join(out_dir, FONT_GLOB))
      end

      # nameID → the value every shipped face must carry.
      def expected_records
        { 1 => Essenfont::Otc::Naming.family, 5 => Essenfont::Otc::Naming.version_record }
      end
    end
  end
end
