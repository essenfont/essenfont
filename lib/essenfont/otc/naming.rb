# frozen_string_literal: true

module Essenfont
  module Otc
    module Naming
      FAMILY = "essenfont"
      SUBFAMILY = "Regular"
      COPYRIGHT = "OFL 1.1 + FSung-NC (CJK glyphs)"

      module_function

      def family
        FAMILY
      end

      def version_string
        Version::STRING
      end

      def version_major
        Version::STRING.split(".").map(&:to_i).fetch(0, 0)
      end

      def version_minor
        Version::STRING.split(".").map(&:to_i).fetch(1, 0)
      end

      # The `name` table version record (nameID 5) the compilers write
      # from version_major / version_minor, e.g. "Version 0.6".
      def version_record
        "Version #{version_major}.#{version_minor}"
      end

      # Full name (nameID 4): "essenfont Regular" for the collection
      # faces, "essenfont <Plane>" (e.g. "essenfont BMP") for a
      # single-plane export.
      # @param plane [String, Symbol, nil] plane short name
      def full_name(plane = nil)
        "#{FAMILY} #{plane || SUBFAMILY}"
      end

      # PostScript name (nameID 6): "essenfont-Regular" for the
      # collection faces, "essenfont-<Plane>" (e.g. "essenfont-BMP") for
      # a single-plane export. No spaces — PostScript names must be a
      # single token.
      # @param plane [String, Symbol, nil] plane short name
      def postscript_name(plane = nil)
        "#{FAMILY}-#{plane || SUBFAMILY}"
      end
    end
  end
end
