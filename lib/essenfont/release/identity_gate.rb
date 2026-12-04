# frozen_string_literal: true

require "fontisan"

module Essenfont
  module Release
    # Raised by {IdentityGate.check!} when a shipped font file carries an
    # un-set or unexpected `name` table, or when the per-plane files do
    # not carry every codepoint of their plane.
    class IdentityError < StandardError; end

    # IdentityGate: release-time sanity checks on the shipped fonts.
    #
    # 1. Name tables. fontisan's compilers fall back to "Untitled" /
    #    "Version 0.0" when a Stitcher has no fontinfo
    #    (essenfont/essenfont#63: every per-plane TTF/WOFF2 shipped as
    #    "Untitled Regular"). Fails the release when, for any font file:
    #    - the `name` table or any of nameID 1/4/5/6 is missing;
    #    - any record still reads "Untitled", or the version is
    #      "Version 0.0";
    #    - the family (nameID 1) or version (nameID 5) drifted from
    #      Otc::Naming.
    #    Faces of a collection (OTC/TTC) are checked individually; WOFF
    #    and WOFF2 are decoded and checked like any other face.
    #
    # 2. Per-plane completeness (essenfont/essenfont#72: a split plane
    #    used to ship as one file holding only its last face). For every
    #    plane the OTC serves, the union of the shipped per-plane TTFs'
    #    cmaps must equal that plane's codepoints in the OTC. The WOFF
    #    and WOFF2 assets are encoded from exactly those TTFs.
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
      # @return [Array<Failure>] empty when every shipped font passes
      def check(out_dir:)
        identity_failures(out_dir) + completeness_failures(out_dir)
      end

      # @param out_dir [String] release output directory
      # @raise [IdentityError] when any shipped font fails a check
      def check!(out_dir:)
        identity = identity_failures(out_dir)
        completeness = completeness_failures(out_dir)
        return if identity.empty? && completeness.empty?

        raise IdentityError,
              "shipped fonts failed the release gate:\n" \
              "#{(identity + completeness).map { |f| "  - #{f.message}" }.join("\n")}"
      end

      # Name-table failures of every font file in the release directory.
      # @param out_dir [String]
      # @return [Array<Failure>]
      def identity_failures(out_dir)
        font_files(out_dir).flat_map { |path| check_file(path) }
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

      # For every plane the OTC serves, the union of the shipped
      # per-plane TTFs' cmaps must equal the plane's codepoints in the
      # OTC. Skipped when the release holds no OTC (a per-plane-only
      # build has nothing to compare against).
      # @param out_dir [String]
      # @return [Array<Failure>]
      def completeness_failures(out_dir)
        otc_path = File.join(out_dir, CoverageManifest::OTC_FILE)
        return [] unless File.exist?(otc_path)

        expected = otc_plane_codepoints(otc_path)
        shipped = per_plane_file_codepoints(out_dir)

        expected.filter_map do |number, codepoints|
          got = shipped[number] || Set.new
          next if got == codepoints

          Failure.new(
            path: otc_path,
            description: "plane #{plane_name(number)} maps #{codepoints.size} codepoints " \
                         "but its per-plane files map #{got.size} " \
                         "(#{(codepoints - got).size} missing, #{(got - codepoints).size} unexpected)"
          )
        end
      end

      # @param otc_path [String]
      # @return [Hash{Integer => Set<Integer>}] plane number → codepoints
      #   mapped by the OTC's faces of that plane
      def otc_plane_codepoints(otc_path)
        face_count = Fontisan::Collection::Reader.open(otc_path).face_count
        (0...face_count).each_with_object(Hash.new { |h, k| h[k] = Set.new }) do |index, planes|
          cps = Fontisan::FontLoader.load(otc_path, font_index: index)
                                    .table("cmap")&.unicode_mappings&.keys || []
          planes[cps.first >> 16].merge(cps) unless cps.empty?
        end
      end

      # @param out_dir [String]
      # @return [Hash{Integer => Set<Integer>}] plane number → codepoints
      #   mapped by the shipped per-plane TTFs of that plane
      def per_plane_file_codepoints(out_dir)
        numbers = plane_numbers_by_name
        WoffEncoder.per_plane_ttfs(out_dir).each_with_object(Hash.new { |h, k| h[k] = Set.new }) do |path, planes|
          number = numbers[Release.per_plane_of(path)]
          next unless number

          cps = Fontisan::FontLoader.load(path).table("cmap")&.unicode_mappings&.keys || []
          planes[number].merge(cps)
        end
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

      # @return [Hash{String => Integer}] plane short name → plane number
      def plane_numbers_by_name
        Essenfont::UcodeRef.catalog.all_planes.each_with_object({}) do |plane, numbers|
          numbers[plane.short_name.to_s] = plane.number if plane.short_name
        end
      end

      # @param number [Integer]
      # @return [String] plane short name, or "plane_<n>" when it has none
      def plane_name(number)
        Essenfont::UcodeRef.catalog.find_plane(number)&.short_name || "plane_#{number}"
      end
    end
  end
end
