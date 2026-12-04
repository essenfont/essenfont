# frozen_string_literal: true

require "set"
require "fontisan"

module Essenfont
  module Release
    # Raised by {IdentityGate.check!} when a shipped font file carries an
    # un-set or unexpected `name` table, or when a face of the OTC is
    # not carried by a per-plane file.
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
    #    used to ship as one file holding only its last face). Every
    #    face of the OTC must be carried, cmap for cmap, by one shipped
    #    per-plane TTF, and every shipped TTF must be one of the OTC's
    #    faces. The WOFF and WOFF2 assets are encoded from exactly
    #    those TTFs.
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

      # For every face of the OTC there must be exactly one shipped
      # per-plane TTF whose cmap equals that face's cmap, and every
      # shipped TTF must be one of the OTC's faces.
      #
      # Faces are matched by their codepoints, not by name or position:
      # every face also carries the base repertoire (a few hundred BMP
      # and SMP marks, the tag and the variation-selector planes) on top
      # of its own plane, so neither a face's first codepoint nor the
      # order of the planes (plane 3 precedes plane 1 in the collection)
      # tells which plane a face serves. The WOFF and WOFF2 assets are
      # encoded from exactly these TTFs.
      #
      # Skipped when the release holds no OTC (a per-plane-only build
      # has nothing to compare against).
      # @param out_dir [String]
      # @return [Array<Failure>]
      def completeness_failures(out_dir)
        otc_path = File.join(out_dir, CoverageManifest::OTC_FILE)
        return [] unless File.exist?(otc_path)

        faces = otc_face_codepoints(otc_path)
        return [] if faces.empty?

        shipped = per_plane_file_codepoints(out_dir)
        base = faces.reduce(:&)                 # the repertoire every face carries
        served = faces.map { |cps| cps - base } # the codepoints of the face's own plane

        faces.each_with_index.filter_map do |codepoints, index|
          next if shipped.any? { |_, cps| cps == codepoints }

          plane = served[index].empty? ? nil : plane_name(served[index].first >> 16)
          Failure.new(
            path: otc_path,
            description: "face #{index}#{plane ? " (plane #{plane})" : ''}, " \
                         "#{codepoints.size} codepoints, is carried by no per-plane file"
          )
        end + shipped.filter_map do |path, codepoints|
          next if faces.any? { |cps| cps == codepoints }

          Failure.new(path: path,
                      description: "maps #{codepoints.size} codepoints matching no face of the OTC")
        end
      end

      # @param otc_path [String]
      # @return [Array<Set<Integer>>] one set of codepoints per OTC face,
      #   in face order
      def otc_face_codepoints(otc_path)
        face_count = Fontisan::Collection::Reader.open(otc_path).face_count
        (0...face_count).map do |index|
          cps = Fontisan::FontLoader.load(otc_path, font_index: index)
                           .table("cmap")&.unicode_mappings&.keys
          Set.new(cps)
        end
      end

      # @param out_dir [String]
      # @return [Array<Array(String, Set<Integer>)>] the shipped per-plane
      #   TTFs with the codepoints each maps
      def per_plane_file_codepoints(out_dir)
        WoffEncoder.per_plane_ttfs(out_dir).map do |path|
          cps = Fontisan::FontLoader.load(path).table("cmap")&.unicode_mappings&.keys
          [path, Set.new(cps)]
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

      # @param number [Integer]
      # @return [String] plane short name, or "plane_<n>" when it has none
      def plane_name(number)
        Essenfont::UcodeRef.catalog.find_plane(number)&.short_name || "plane_#{number}"
      end
    end
  end
end
