# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe Essenfont::Release::IdentityGate do
  let(:donor_dir) do
    ENV.fetch("ESSENFONT_DONOR_DIR",
              File.expand_path("../../../references/input-fonts", __dir__))
  end
  let(:multani_path) { File.join(donor_dir, "NotoSansMultani-Regular.ttf") }
  let(:adlam_path)   { File.join(donor_dir, "NotoSansAdlam-Regular.ttf") }

  let(:donors) do
    {
      noto_multani: Essenfont::Donor::Info.new(label: :noto_multani,
                                               font: Fontisan::FontLoader.load(multani_path)),
      noto_adlam: Essenfont::Donor::Info.new(label: :noto_adlam,
                                             font: Fontisan::FontLoader.load(adlam_path))
    }
  end

  let(:cp_map) do
    map = {}
    donors.each_value do |d|
      d.font.table("cmap").unicode_mappings.each { |cp, gid| map[cp] ||= { label: d.label, gid: gid } }
    end
    map
  end

  # A real font with fontisan's compiler defaults: no set_info, so the
  # compiler writes "Untitled" / "Version 0.0" — the defect the gate exists for.
  def write_unnamed_font(path, font)
    stitcher = Fontisan::Stitcher.new
    stitcher.add_source(:donor, font)
    cps = font.table("cmap").unicode_mappings.keys.first(20)
    stitcher.include_codepoints(cps, from: :donor, into: :main)
    stitcher.write_to(path, format: :ttf, subfont: :main)
  end

  before do
    skip "donor fonts missing" unless File.exist?(multani_path) && File.exist?(adlam_path)
  end

  describe ".check on a real release set" do
    it "passes for the OTC plus its named per-plane TTF/WOFF/WOFF2" do
      Dir.mktmpdir("identity-ok-") do |dir|
        build = Essenfont::Otc::Build.new(cp_map: cp_map, donors: donors)
        build.call(output_path: File.join(dir, "Essenfont-Regular.otc"))
        build.write_per_plane_ttfs(out_dir: dir)
        Essenfont::Release::WoffEncoder.encode(
          out_dir: dir, cache: Essenfont::BuildCache.new(cache_dir: File.join(dir, "cache"))
        )

        expect(described_class.font_files(dir).size).to eq(7)
        expect(described_class.check(out_dir: dir)).to be_empty
        expect { described_class.check!(out_dir: dir) }.not_to raise_error
      end
    end
  end

  describe ".check on un-set name tables" do
    it "reports Untitled / Version 0.0 records on a standalone font" do
      Dir.mktmpdir("identity-bad-") do |dir|
        path = File.join(dir, "Essenfont-BMP.ttf")
        write_unnamed_font(path, donors[:noto_multani].font)

        failures = described_class.check(out_dir: dir)
        messages = failures.map(&:message)
        expect(messages).to all(include("Essenfont-BMP.ttf"))
        expect(messages).to include(a_string_matching(/nameID 1 \(family\) is un-set: "Untitled"/))
        expect(messages).to include(a_string_matching(/nameID 6 \(PostScript name\) is un-set: "Untitled-Regular"/))
        expect(messages).to include(a_string_matching(/nameID 5 is "Version 0\.0"/))
      end
    end

    it "checks every face of a collection" do
      Dir.mktmpdir("identity-ttc-") do |dir|
        path = File.join(dir, "Essenfont-Regular.ttc")
        stitcher = Fontisan::Stitcher.new
        donors.each_value { |d| stitcher.add_source(d.label, d.outline_source) }
        cp_map.each { |cp, info| stitcher.include_codepoints([cp], from: info[:label], into: "plane_#{cp >> 16}") }
        stitcher.write_collection(path, format: :ttf)

        failures = described_class.check_file(path)
        expect(failures.map(&:face_index).uniq).to eq([0, 1])
        expect(failures.map(&:message)).to all(match(/face \d+: .*(Untitled|Version 0\.0)/))
        [0, 1].each do |face|
          expect(failures.map(&:message))
            .to include(a_string_matching(/face #{face}: nameID 1 \(family\) is un-set: "Untitled"/))
        end
      end
    end

    it "reports a font whose family or version drifted from Otc::Naming" do
      Dir.mktmpdir("identity-drift-") do |dir|
        path = File.join(dir, "Essenfont-BMP.ttf")
        stitcher = Fontisan::Stitcher.new
        stitcher.add_source(:donor, donors[:noto_multani].font)
        stitcher.set_info(family_name: "Essenfont", style_name: "Regular", version_major: 0, version_minor: 1)
        stitcher.include_codepoints(cp_map.keys.first(20), from: :donor, into: :main)
        stitcher.write_to(path, format: :ttf, subfont: :main)

        messages = described_class.check(out_dir: dir).map(&:message)
        expect(messages).to include(a_string_matching(/nameID 1 is "Essenfont", expected "essenfont"/))
        expect(messages).to include(a_string_matching(/nameID 5 is "Version 0\.1", expected/))
      end
    end
  end

  describe ".check!" do
    it "raises IdentityError listing every failing file" do
      Dir.mktmpdir("identity-raise-") do |dir|
        write_unnamed_font(File.join(dir, "Essenfont-BMP.ttf"), donors[:noto_multani].font)

        expect { described_class.check!(out_dir: dir) }
          .to raise_error(Essenfont::Release::IdentityError, /Essenfont-BMP\.ttf nameID 1 \(family\) is un-set/)
      end
    end

    it "passes silently when the directory holds no font files" do
      Dir.mktmpdir("identity-empty-") do |dir|
        expect { described_class.check!(out_dir: dir) }.not_to raise_error
      end
    end
  end
end
