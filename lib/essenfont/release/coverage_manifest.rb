# frozen_string_literal: true

require "json"
require "time"
require "fontisan"

module Essenfont
  module Release
    # CoverageManifest: emits coverage.json for the website.
    #
    # Every count comes from the built fonts' cmaps. The totals are the
    # union of every OTC face's Unicode cmap (essenfont/essenfont#64:
    # summing the per-plane TTFs undercounted, because a plane that
    # overflows the 65,535-glyph cap is split across several OTC faces),
    # and each subfont entry reports the share of that union in its
    # plane. Per-plane assets ship one file per OTC face
    # (essenfont/essenfont#72), so a subfont entry lists every shipped
    # file of its plane with its own URLs. When no OTC is present (a
    # per-plane-only build), the per-plane TTFs are read instead.
    module CoverageManifest
      OTC_FILE = "Essenfont-Regular.otc"

      # One face of the collection, or one standalone per-plane TTF.
      Face = Struct.new(:glyph_count, :codepoints, keyword_init: true)

      module_function

      # Build the manifest hash from the built fonts in out_dir.
      # @return [Hash]
      def build(out_dir:)
        catalog = Essenfont::UcodeRef.catalog
        assigned_total = Essenfont::UcodeRef.assigned_count
        otc_path = File.join(out_dir, OTC_FILE)
        otc_present = File.exist?(otc_path)

        faces = otc_present ? collection_faces(otc_path) : per_plane_ttf_faces(out_dir)
        codepoints = faces.each_with_object(Set.new) { |f, union| union.merge(f.codepoints) }
        cps_by_plane = codepoints.group_by { |cp| plane_number(cp) }
        faces_by_plane = faces_by_carrier(out_dir, faces)
        files_by_plane = per_plane_files(out_dir).group_by { |file| file[:plane] }

        subfonts = catalog.all_planes.filter_map do |plane|
          next unless plane.short_name && Release::PLANES.include?(plane.short_name.to_sym)

          cps = cps_by_plane[plane.number] || []
          plane_faces = faces_by_plane[plane.short_name.to_s] || []
          plane_files = files_by_plane[plane.short_name.to_s] || []
          next if cps.empty? && plane_faces.empty? && plane_files.empty?

          plane_subfont(plane, cps, plane_faces, plane_files)
        end

        total_cps = codepoints.size

        {
          unicode_version: Essenfont::UcodeRef.unicode_version,
          essenfont_version: Essenfont::Otc::Version::STRING,
          released_at: Time.now.utc.iso8601,
          otc_url: OTC_FILE,
          otc_size_bytes: otc_present ? File.size(otc_path) : nil,
          otc_face_count: otc_present ? faces.size : nil,
          total_codepoints: total_cps,
          total_assigned: assigned_total,
          coverage_percent: (total_cps.to_f / assigned_total * 100).round(2),
          subfonts: subfonts
        }
      end

      # Build and write coverage.json to out_dir.
      # @return [Hash] the manifest that was written
      def emit(out_dir:)
        manifest = build(out_dir:)
        File.write(File.join(out_dir, "coverage.json"), JSON.pretty_generate(manifest))
        manifest
      end

      # @param plane [Ucode::Plane]
      # @param cps [Array<Integer>] codepoints of the union in this plane
      # @param plane_faces [Array<Face>] faces serving this plane
      # @param plane_files [Array<Hash>] shipped per-plane files of this plane
      # @return [Hash] one `subfonts` entry
      def plane_subfont(plane, cps, plane_faces, plane_files)
        entry = {
          name: plane.short_name.to_s,
          plane: plane.number,
          display_name: plane.display_name,
          range: Release::PLANE_RANGES[plane.short_name.to_sym] ||
                 "U+#{plane.range.begin.to_s(16).upcase}..U+#{plane.range.end.to_s(16).upcase}",
          face_count: plane_faces.size,
          glyph_count: plane_faces.sum(&:glyph_count),
          codepoint_count: cps.size,
          files: plane_files
        }
        return entry unless plane_files.size == 1

        # A plane shipped as one file keeps its URLs at the top level.
        urls = plane_files.first.slice(:ttf_url, :woff_url, :woff2_url)
        entry.merge(urls)
      end

      # The shipped per-plane files, one record per TTF, in stem order:
      # {plane:, name:, ttf_url:, woff_url:, woff2_url:} — the woff /
      # woff2 URLs appear only when that file is shipped too.
      # @param out_dir [String]
      # @return [Array<Hash>]
      def per_plane_files(out_dir)
        WoffEncoder.per_plane_ttfs(out_dir).map do |ttf|
          stem = Release.per_plane_stem(ttf)
          file = { plane: Release.per_plane_of(stem), name: stem.to_s, ttf_url: File.basename(ttf) }
          %i[woff woff2].each do |format|
            name = "Essenfont-#{stem}.#{format}"
            file[:"#{format}_url"] = name if File.exist?(File.join(out_dir, name))
          end
          file
        end
      end

      # Each face is carried by one shipped per-plane file, whose stem
      # names the plane (the identity gate holds the two to a bijection),
      # so a face belongs to the plane of the file with the same cmap. Its
      # first codepoint cannot say: every face of the collection also
      # carries the repertoire shared by all of them, and starts with one
      # of those codepoints.
      # @param out_dir [String]
      # @param faces [Array<Face>]
      # @return [Hash<String, Array<Face>>] faces grouped by plane short name
      def faces_by_carrier(out_dir, faces)
        per_plane_files(out_dir).each_with_object({}) do |file, groups|
          path = File.join(out_dir, file[:ttf_url])
          carrier = Set.new(face_of(Fontisan::FontLoader.load(path)).codepoints)
          face = faces.find { |f| Set.new(f.codepoints) == carrier }
          (groups[file[:plane]] ||= []) << face if face
        end
      end

      # Every face of the OTC, read through fontisan.
      # @param otc_path [String]
      # @return [Array<Face>]
      def collection_faces(otc_path)
        face_count = Fontisan::Collection::Reader.open(otc_path).face_count
        (0...face_count).map { |i| face_of(Fontisan::FontLoader.load(otc_path, font_index: i)) }
      end

      # The shipped per-plane TTFs, one Face per file.
      # @param out_dir [String]
      # @return [Array<Face>]
      def per_plane_ttf_faces(out_dir)
        WoffEncoder.per_plane_ttfs(out_dir).map { |path| face_of(Fontisan::FontLoader.load(path)) }
      end

      # @param font [TrueTypeFont, OpenTypeFont]
      # @return [Face]
      def face_of(font)
        Face.new(
          glyph_count: font.table("maxp")&.num_glyphs || 0,
          codepoints: (font.table("cmap")&.unicode_mappings || {}).keys
        )
      end

      # @param codepoint [Integer, nil]
      # @return [Integer, nil] the Unicode plane number
      def plane_number(codepoint)
        codepoint && (codepoint >> 16)
      end
    end
  end
end
