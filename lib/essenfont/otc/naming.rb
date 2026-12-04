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

      # The stem of one per-plane face's file name and names: the plane
      # short name when the plane is a single face ("BMP"), or
      # "<Plane>-<n>" for the n-th face of a plane that the 65,535-glyph
      # cap splits across several faces ("SIP-2").
      # @param plane [String, Symbol] plane short name
      # @param face [Integer, nil] 1-based face number within a split plane
      def face_stem(plane, face = nil)
        face ? "#{plane}-#{face}" : plane.to_s
      end

      # Full name (nameID 4): "essenfont Regular" for the collection
      # faces, "essenfont <Plane>" (e.g. "essenfont BMP") for a plane
      # that is one face, "essenfont <Plane> <n>" (e.g. "essenfont SIP 2")
      # for one face of a split plane.
      # @param plane [String, Symbol, nil] plane short name
      # @param face [Integer, nil] 1-based face number within a split plane
      def full_name(plane = nil, face = nil)
        return "#{FAMILY} #{SUBFAMILY}" unless plane
        return "#{FAMILY} #{plane}" unless face

        "#{FAMILY} #{plane} #{face}"
      end

      # PostScript name (nameID 6): "essenfont-Regular" for the
      # collection faces, "essenfont-<Plane>" (e.g. "essenfont-BMP") for
      # a plane that is one face, "essenfont-<Plane>-<n>" (e.g.
      # "essenfont-SIP-2") for one face of a split plane. No spaces —
      # PostScript names must be a single token.
      # @param plane [String, Symbol, nil] plane short name
      # @param face [Integer, nil] 1-based face number within a split plane
      def postscript_name(plane = nil, face = nil)
        "#{FAMILY}-#{face_stem(plane || SUBFAMILY, face)}"
      end
    end
  end
end
