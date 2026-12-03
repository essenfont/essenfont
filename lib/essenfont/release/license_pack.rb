# frozen_string_literal: true

require "json"
require "csv"
require "fileutils"
require "zip"

module Essenfont
  module Release
    # LicensePack: attribution pack for the assembled font.
    #
    # Emits LICENSE-SOURCES.md (per-donor summary), license-overview.csv,
    # fsung-nc-filter.txt (codepoints under a restricted license),
    # LICENSE.md (every donor's copyright notice + full license text,
    # resolved by {LicenseText}), and license-pack.zip.
    #
    # A donor whose license text cannot be resolved fails the release
    # before any file is written (essenfont/essenfont#65: every section
    # used to ship a "(license file not found)" placeholder).
    module LicensePack
      module_function

      # @param out_dir [String] release output directory
      # @param cp_map [Essenfont::CpMap, nil] codepoint→donor map (nil = block-only summary)
      # @param manifest [Essenfont::Manifest::Collection] donor registry
      # @param attributions [Release::Attributions] the ATTRIBUTIONS.md record
      # @param license_path [String] the SIL OFL 1.1 template (the repo's LICENSE)
      def emit(out_dir:, cp_map: nil, manifest: Essenfont::Manifest.load,
               attributions: Attributions.load, license_path: LicenseText::Ofl::LICENSE_PATH)
        texts = resolve_texts(manifest, attributions, license_path)
        cps_by_donor = group_codepoints_by_donor(cp_map)

        pack_dir = File.join(out_dir, "license-pack")
        FileUtils.mkdir_p(pack_dir)

        emit_markdown(pack_dir, manifest, cps_by_donor, attributions)
        emit_csv(pack_dir, manifest, cps_by_donor)
        emit_nc_filter(pack_dir, manifest, cps_by_donor)
        emit_concat_license(pack_dir, manifest, cps_by_donor, texts)
        zip_pack(out_dir, pack_dir)

        nc_cps = restricted_codepoints(manifest, cps_by_donor).size
        puts "  license-pack: #{manifest.size} donors, #{nc_cps} NC cps"
      end

      # Resolve the license text of every donor.
      # @raise [LicenseText::UnresolvedError] listing every unresolved donor
      # @return [Hash{Symbol => LicenseText::Text}] keyed by donor label
      def resolve_texts(manifest, attributions, license_path)
        ofl_text = File.exist?(license_path) ? LicenseText::Ofl.license_text(license_path) : nil

        errors = []
        texts = manifest.each_with_object({}) do |entry, resolved|
          attribution = attributions.find_by_file(File.basename(entry.file.to_s))
          begin
            resolved[entry.label] = LicenseText.resolve(
              entry,
              name_records: LicenseText.donor_name_records(entry),
              attribution: attribution,
              ofl_text: ofl_text
            )
          rescue LicenseText::UnresolvedError => e
            errors << "  - #{e.message}"
          end
        end

        unless errors.empty?
          raise LicenseText::UnresolvedError,
                "license text unresolved for #{errors.size} donor(s):\n#{errors.join("\n")}"
        end

        texts
      end

      def group_codepoints_by_donor(cp_map)
        return {} unless cp_map

        cp_map.donor_labels.each_with_object(Hash.new { |h, k| h[k] = [] }) do |(cp, label), h|
          h[label] << cp
        end
      end

      # Donors whose license carries extra conditions (FSung-NC).
      # @return [Array<Essenfont::Manifest::Entry>]
      def restricted_entries(manifest)
        manifest.select { |entry| manifest.restricted?(entry) }
      end

      # Codepoints assigned to restricted donors, sorted and unique.
      # @return [Array<Integer>]
      def restricted_codepoints(manifest, cps_by_donor)
        restricted_entries(manifest).flat_map { |e| cps_by_donor[e.label] || [] }.sort.uniq
      end

      def emit_markdown(pack_dir, manifest, cps_by_donor, attributions)
        out = ["# Essenfont license sources", "",
               "Assembled from #{manifest.size} donor fonts. Per-donor attribution:", ""]

        manifest.each do |entry|
          cps = cps_by_donor[entry.label] || []
          out << "## #{entry.family} (#{entry.license})"
          out << ""
          out << "- Files: #{Array(entry.file).join(', ')}"
          out << "- Covers: #{cps.size} codepoints"
          if manifest.restricted?(entry)
            out << "- **Restriction:** #{manifest.condition_for(entry.license)&.restriction_note}"
            author = attributions.find_by_file(File.basename(entry.file.to_s))&.author
            out << "  Contact for permission: #{author}" if author
          end
          out << "- Source: #{entry.url}" if entry.url
          out << ""
        end

        total_cps = cps_by_donor.values.sum(&:size)
        nc_cps = restricted_codepoints(manifest, cps_by_donor).size
        ofl_cps = total_cps - nc_cps
        out << "## Summary"
        out << ""
        out << "- Total codepoints: #{total_cps}"
        out << "- OFL-only cps: #{ofl_cps} (#{pct(ofl_cps, total_cps)})"
        out << "- FSung-NC cps: #{nc_cps} (#{pct(nc_cps, total_cps)}) — non-commercial restriction"
        out << ""

        File.write(File.join(pack_dir, "LICENSE-SOURCES.md"), out.join("\n"))
      end

      def emit_csv(pack_dir, manifest, cps_by_donor)
        CSV.open(File.join(pack_dir, "license-overview.csv"), "wb") do |csv|
          csv << %w[donor family license covers_count first_cp last_cp source_url sha256]
          manifest.each do |entry|
            cps = cps_by_donor[entry.label] || []
            csv << [
              entry.label, entry.family, entry.license, cps.size,
              cps.min ? "0x#{cps.min.to_s(16).upcase}" : "",
              cps.max ? "0x#{cps.max.to_s(16).upcase}" : "",
              entry.url || "", entry.sha256 || ""
            ]
          end
        end
      end

      # Codepoints under a restricted license, one uppercase hex value
      # per line, numerically sorted and without a header — the format
      # TODO.enhancements/09-license-attribution-pack.md documents for
      # `comm -23 my-cps.txt fsung-nc-filter.txt`.
      def emit_nc_filter(pack_dir, manifest, cps_by_donor)
        nc_cps = restricted_codepoints(manifest, cps_by_donor)
        File.write(File.join(pack_dir, "fsung-nc-filter.txt"),
                   "#{nc_cps.map { |cp| format('%04X', cp) }.join("\n")}\n")
      end

      # LICENSE.md: every donor's copyright notice + full license text.
      def emit_concat_license(pack_dir, manifest, cps_by_donor, texts)
        out = [
          "# Essenfont — donor license texts", "",
          "essenfont v#{Essenfont::Otc::Version::STRING} assembles glyphs from " \
          "#{manifest.size} donor fonts. Each section carries the donor's " \
          "copyright notice together with the full text of the license its " \
          "glyphs are redistributed under. The attribution record is " \
          "`references/input-fonts/ATTRIBUTIONS.md`."
        ]

        manifest.each_with_index do |entry, i|
          text = texts.fetch(entry.label)
          cps = cps_by_donor[entry.label] || []

          out << "---" if i.positive?
          out << ""
          out << "# #{entry.family} (#{entry.label})"
          out << ""
          out << "- License: #{text.license} — #{text.title}"
          out << "- Copyright: #{text.copyright}"
          out << "- License notice: #{text.notice}" unless text.notice.to_s.strip.empty?
          out << "- Author: #{entry.author}" unless entry.author.to_s.strip.empty?
          out << "- Source: #{entry.url}" if entry.url
          out << "- Files: #{Array(entry.file).join(', ')}"
          out << "- Covers: #{cps.size} codepoints"
          if manifest.restricted?(entry)
            out << "- **Restriction:** #{manifest.condition_for(entry.license)&.restriction_note} " \
                   "(#{entry.license})"
          end
          out << ""

          out << "## #{text.title}"
          out << ""
          out << text.body
          out << ""
        end
        File.write(File.join(pack_dir, "LICENSE.md"), out.join("\n"))
      end

      def zip_pack(out_dir, pack_dir)
        Zip::File.open(File.join(out_dir, "license-pack.zip"), Zip::File::CREATE) do |zip|
          Dir.children(pack_dir).each { |f| zip.add(f, File.join(pack_dir, f)) }
        end
      end

      def pct(part, total)
        return "0%" if total.zero?

        "#{(part.to_f / total * 100).round(1)}%"
      end
    end
  end
end
