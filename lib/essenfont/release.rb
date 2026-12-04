# frozen_string_literal: true

require "json"
require "time"

module Essenfont
  # Release namespace — artifact emitters for the release pipeline.
  #
  # Each module owns one release artifact (coverage manifest, provenance,
  # license pack, SVG exports, npm package). Both the standalone scripts
  # in scripts/emit_*.rb and scripts/release.rb delegate here —
  # previously each had its own copy of the logic, and they had drifted.
  module Release
    autoload :Attributions,     "essenfont/release/attributions"
    autoload :CoverageManifest, "essenfont/release/coverage_manifest"
    autoload :IdentityGate,     "essenfont/release/identity_gate"
    autoload :LicensePack,      "essenfont/release/license_pack"
    autoload :LicenseText,      "essenfont/release/license_text"
    autoload :ManifestWriter,   "essenfont/release/manifest_writer"
    autoload :NpmPackage,       "essenfont/release/npm_package"
    autoload :Provenance,       "essenfont/release/provenance"
    autoload :SriHashes,        "essenfont/release/sri_hashes"
    autoload :SvgExports,       "essenfont/release/svg_exports"
    autoload :WoffEncoder,      "essenfont/release/woff_encoder"

    PLANES = %i[BMP SMP SIP TIP SSP].freeze
    PLANE_RANGES = {
      BMP: "U+0000-FFFF",
      SMP: "U+10000-1FFFF",
      SIP: "U+20000-2FFFF",
      TIP: "U+30000-3FFFF",
      SSP: "U+E0000-EFFFF"
    }.freeze

    # Per-plane asset file stem: "<Plane>" for a plane that is one face
    # of the OTC, "<Plane>-<n>" for the n-th face of a plane that the
    # 65,535-glyph cap splits across several faces (essenfont/essenfont#72).
    PER_PLANE_STEM = /\A(#{PLANES.join('|')})(?:-(\d+))?\z/

    class << self
      # @param file_name [String] e.g. "Essenfont-SIP-2.woff2"
      # @return [String, nil] the stem, "SIP-2", when the file is a
      #   per-plane asset; nil otherwise
      def per_plane_stem(file_name)
        stem = File.basename(file_name.to_s, ".*").sub(/\AEssenfont-/, "")
        stem.match?(PER_PLANE_STEM) ? stem : nil
      end

      # @param file_name [String]
      # @return [String, nil] the plane short name of a per-plane asset
      def per_plane_of(file_name)
        stem = per_plane_stem(file_name)
        stem&.split("-", 2)&.first
      end
    end
  end
end
