# frozen_string_literal: true

require "spec_helper"
require "tmpdir"
require "zip"

RSpec.describe Essenfont::Release::LicensePack do
  let(:donor_dir) do
    ENV.fetch("ESSENFONT_DONOR_DIR",
              File.expand_path("../../../references/input-fonts", __dir__))
  end
  let(:multani_path) { File.join(donor_dir, "NotoSansMultani-Regular.ttf") }
  let(:fsung_path)   { File.join(donor_dir, "FSung-m.ttf") }

  # Three donors exercising every resolution path: a font that carries
  # nameID 0/13, a restricted donor quoted from ATTRIBUTIONS.md, and an
  # OFL donor whose file is not on disk (path_local_only), so its
  # copyright comes from the ATTRIBUTIONS.md record.
  let(:donor_hashes) do
    [
      { "label" => "noto-sans-multani", "family" => "Noto Sans Multani",
        "file" => multani_path, "license" => "OFL",
        "url" => "https://github.com/notofonts/multani", "author" => "Google (Noto Project)" },
      { "label" => "fsung-m", "family" => "Full-Sung",
        "file" => fsung_path, "license" => "FSung-NC",
        "url" => "https://drive.google.com/file/d/1m0-WYAXbEz3lxJrti25ZvWv6LkHjMp2X/view",
        "author" => "F.G. Wang (fgwang.blogspot.com)" },
      { "label" => "noto-serif-tangut", "family" => "Noto Serif Tangut",
        "file" => File.join(donor_dir, "not-on-disk/NotoSerifTangut-Regular.otf"),
        "license" => "OFL", "url" => "https://notofonts.github.io/tangut/" }
    ]
  end

  let(:conditions) do
    [{ "id" => "FSung-NC", "restriction" => "no-commercial-use",
       "restriction_summary" => "Commercial use of FSung-derived glyphs is prohibited.",
       "statement" => "現將此成果無條件分享出來", "applies_to" => ["fsung-m"] }]
  end

  let(:manifest) do
    Essenfont::Manifest.from_hash("donors" => donor_hashes, "accepted_with_conditions" => conditions)
  end

  let(:cp_map) do
    Essenfont::CpMap.new(
      0x10980 => { label: :'noto-sans-multani', gid: 4 },
      0x4E00 => { label: :'fsung-m', gid: 7 },
      0x4E01 => { label: :'fsung-m', gid: 8 },
      0x17000 => { label: :'noto-serif-tangut', gid: 9 }
    )
  end

  before do
    skip "donor fonts missing" unless File.exist?(multani_path) && File.exist?(fsung_path)
  end

  def emit_pack(dir, pack_manifest = manifest, pack_cp_map = cp_map)
    described_class.emit(out_dir: dir, cp_map: pack_cp_map, manifest: pack_manifest,
                         attributions: Essenfont::Release::Attributions.load)
  end

  def pack_file(dir, name)
    File.read(File.join(dir, "license-pack", name))
  end

  describe ".emit" do
    it "ships every donor's copyright notice with its full license text" do
      Dir.mktmpdir("license-pack-spec-") do |dir|
        emit_pack(dir)
        license_md = pack_file(dir, "LICENSE.md")

        expect(license_md.scan(/^# .+ \(.+\)$/)).to contain_exactly(
          "# Noto Sans Multani (noto-sans-multani)", "# Full-Sung (fsung-m)",
          "# Noto Serif Tangut (noto-serif-tangut)"
        )
        expect(license_md).not_to include("license file not found")

        # OFL donor with a font on disk: nameID 0 + nameID 13 + OFL body
        name = Fontisan::FontLoader.load(multani_path, mode: Fontisan::LoadingModes::METADATA).table("name")
        expect(license_md).to include("- Copyright: #{name.english_name(0)}")
        expect(license_md).to include("- License notice: #{name.english_name(13)}")
        expect(license_md.scan("SIL OPEN FONT LICENSE Version 1.1").size).to eq(2)
        expect(license_md).to include("PERMISSION & CONDITIONS")

        # OFL donor without a file on disk: copyright from ATTRIBUTIONS.md
        tangut = Essenfont::Release::Attributions.load.find_by_file("NotoSerifTangut-Regular.otf")
        expect(license_md).to include("- Copyright: #{tangut.author} — #{tangut.source}")
      end
    end

    it "quotes the FSung-NC statement from ATTRIBUTIONS.md and flags the restriction" do
      Dir.mktmpdir("license-pack-nc-spec-") do |dir|
        emit_pack(dir)
        fsung = Essenfont::Release::Attributions.load.find_by_file("FSung-m.ttf")
        license_md = pack_file(dir, "LICENSE.md")

        expect(license_md).to include("- License: FSung-NC — Custom non-commercial share + use grant (NOT OFL)")
        expect(license_md).to include(fsung.fields["License statement (zh)"])
        expect(license_md).to include("**License and redistribution note (important):**")
        expect(license_md).to include("NOT OFL")
        expect(license_md).to include("- **Restriction:** Commercial use of FSung-derived glyphs is prohibited. (FSung-NC)")
        expect(license_md).to include("## Custom non-commercial share + use grant (NOT OFL)")
      end
    end

    it "lists the FSung-NC codepoints in fsung-nc-filter.txt" do
      Dir.mktmpdir("license-pack-filter-spec-") do |dir|
        emit_pack(dir)

        expect(pack_file(dir, "fsung-nc-filter.txt")).to eq("4E00\n4E01\n")
      end
    end

    it "summarises the restriction in LICENSE-SOURCES.md and the CSV" do
      Dir.mktmpdir("license-pack-sources-spec-") do |dir|
        emit_pack(dir)
        sources = pack_file(dir, "LICENSE-SOURCES.md")

        expect(sources).to include("## Full-Sung (FSung-NC)")
        expect(sources).to include("- **Restriction:** Commercial use of FSung-derived glyphs is prohibited.")
        expect(sources).to include("Contact for permission: #{Essenfont::Release::Attributions.load.find_by_file('FSung-m.ttf').author}")
        expect(sources).to include("- FSung-NC cps: 2 (50.0%) — non-commercial restriction")

        rows = CSV.parse(pack_file(dir, "license-overview.csv"))
        expect(rows.first).to eq(%w[donor family license covers_count first_cp last_cp source_url sha256])
        expect(rows[1..].map { |r| r[0, 4] }).to contain_exactly(
          ['noto-sans-multani', 'Noto Sans Multani', 'OFL', '1'],
          ["fsung-m", "Full-Sung", "FSung-NC", "2"],
          ['noto-serif-tangut', 'Noto Serif Tangut', 'OFL', '1']
        )
      end
    end

    it "zips the pack and reports the counts" do
      Dir.mktmpdir("license-pack-zip-spec-") do |dir|
        expect { emit_pack(dir) }.to output(/license-pack: 3 donors, 2 NC cps/).to_stdout

        names = Zip::File.open(File.join(dir, "license-pack.zip")) { |z| z.entries.map(&:name) }
        expect(names).to contain_exactly("LICENSE.md", "LICENSE-SOURCES.md",
                                         "license-overview.csv", "fsung-nc-filter.txt")
      end
    end
  end

  describe ".emit with an unresolvable donor" do
    it "fails before writing anything instead of shipping a placeholder" do
      broken = donor_hashes + [
        { "label" => "mystery", "family" => "Mystery", "file" => "/nope/Mystery.ttf",
          "license" => "Proprietary", "author" => "Nobody" }
      ]
      Dir.mktmpdir("license-pack-fail-spec-") do |dir|
        manifest = Essenfont::Manifest.from_hash("donors" => broken, "accepted_with_conditions" => conditions)

        expect { emit_pack(dir, manifest) }
          .to raise_error(Essenfont::Release::LicenseText::UnresolvedError,
                          /license text unresolved for 1 donor.*mystery: no license text for license "Proprietary"/m)
        expect(File.exist?(File.join(dir, "license-pack"))).to be false
        expect(File.exist?(File.join(dir, "license-pack.zip"))).to be false
      end
    end
  end
end
