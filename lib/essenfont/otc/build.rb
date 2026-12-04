# frozen_string_literal: true

module Essenfont
  module Otc
    class Build
      Result = Struct.new(:output_path, :bytes, :subfonts, :subfont_count,
                          keyword_init: true)

      DEFAULT_SUBFONT_FORMAT = :ttf
      DEFAULT_FAMILY = Naming::FAMILY

      attr_reader :cp_map, :donors, :subfont_format, :partitioner, :family,
                  :version

      def initialize(cp_map:, donors:, subfont_format: DEFAULT_SUBFONT_FORMAT,
                     partitioner: default_partitioner,
                     family: DEFAULT_FAMILY, version: Naming.version_string)
        unless cp_map.is_a?(Hash) || cp_map.is_a?(Essenfont::CpMap)
          raise ArgumentError, "cp_map must be a Hash or CpMap, got #{cp_map.class}"
        end
        unless donors.is_a?(Hash)
          raise ArgumentError, "donors must be a Hash, got #{donors.class}"
        end

        @cp_map = coerce_cp_map(cp_map)
        @donors = donors
        @subfont_format = subfont_format
        @partitioner = partitioner
        @family = family
        @version = version
      end

      def call(output_path:)
        blueprint = partitioner.call(cp_map.donor_labels)
        stitcher = Fontisan::Stitcher.new
        donors.each_value do |d|
          stitcher.add_source(d.label, d.outline_source, remap: d.remap)
        end
        stitcher.set_info(base_info_values)

        blueprint.apply_to(stitcher)

        collection = stitcher.write_collection(output_path, format: subfont_format)

        MetricsPass.recompute!(collection.path)

        Result.new(
          output_path: collection.path,
          bytes: collection.bytes,
          subfonts: collection.subfonts.map(&:to_h),
          subfont_count: collection.face_count
        )
      end

      # Write one TTF per face of the collection, in the OTC's face
      # order, for legacy clients that cannot enumerate OTC faces
      # (file naming: PerPlaneExport). Returns an Array of
      # {name:, plane:, face:, face_count:, path:, bytes:} records. Used
      # by scripts/build.rb (--format=ttf-per-plane) and
      # scripts/release.rb.
      #
      # Each file is a standalone font, so it carries its own `name`
      # table: family `essenfont`, full name `essenfont <Plane>` (or
      # `essenfont <Plane> <n>`) and PostScript name `essenfont-<Plane>`
      # (or `essenfont-<Plane>-<n>`), per the per-subfont identity in
      # TODO.otc-essenfont/01-otc-format-spec.md. Without set_info the
      # compiler falls back to its "Untitled" / "Version 0.0" defaults.
      def write_per_plane_ttfs(out_dir:)
        blueprint = partitioner.call(cp_map.donor_labels)
        stitcher = Fontisan::Stitcher.new
        donors.each_value do |d|
          stitcher.add_source(d.label, d.outline_source, remap: d.remap)
        end
        blueprint.apply_to(stitcher)

        PerPlaneExport.faces(blueprint, out_dir).map do |face|
          stitcher.set_info(per_plane_info_values(face.plane, face.face))
          stitcher.write_to(face.path, format: :ttf, subfont: face.subfont)
          {
            name: face.stem,
            plane: face.plane,
            face: face.face,
            face_count: face.face_count,
            path: face.path,
            bytes: File.size(face.path)
          }
        end
      end

      # Write a single BMP-only face (legacy TTF or OTF). Returns the
      # output path. Used by scripts/build.rb (--format=ttf / --format=otf).
      def call_single_face(output_path:, format:)
        bmp_map = cp_map.map.select { |cp, _| cp <= 0xFFFF }

        stitcher = Fontisan::Stitcher.new
        donors.each_value do |d|
          stitcher.add_source(d.label, d.outline_source, remap: d.remap)
        end

        first_label = donors.values.first.label
        stitcher.include_notdef(from: first_label, into: :legacy)

        bmp_map.each_slice(1000) do |slice|
          slice.each do |cp, info|
            stitcher.include_codepoints([cp], from: info[:label], into: :legacy)
          end
        end

        stitcher.write_to(output_path, format: format, subfont: :legacy)
        output_path
      end

      private

      def coerce_cp_map(cp_map)
        return cp_map if cp_map.is_a?(Essenfont::CpMap)

        Essenfont::CpMap.new(cp_map)
      end

      def default_partitioner
        Fontisan::Stitcher::PartitionStrategy::ByPlane.new
      end

      def base_info_values
        {
          family_name: family,
          style_name: Naming::SUBFAMILY,
          version_major: Naming.version_major,
          version_minor: Naming.version_minor,
          copyright: Naming::COPYRIGHT
        }
      end

      # UFO fontinfo for one per-plane TTF: the collection's identity
      # plus a full name / PostScript name that carries the plane and,
      # for a split plane, the face number.
      def per_plane_info_values(plane, face)
        base_info_values.merge(
          postscript_full_name: Naming.full_name(plane, face),
          postscript_font_name: Naming.postscript_name(plane, face)
        )
      end
    end
  end
end
