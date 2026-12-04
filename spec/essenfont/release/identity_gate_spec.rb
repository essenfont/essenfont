# frozen_string_literal: true

require "spec_helper"
require "fileutils"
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

  describe ".check per-plane completeness (essenfont/essenfont#72)" do
    # A 20-codepoint cap splits both smoke planes across several faces.
    let(:small_cap_partitioner) do
      Class.new(Fontisan::Stitcher::PartitionStrategy::ByPlane) do
        def call(cp_map, cap: 20) = super
      end.new
    end
    # CFF2 OTC as scripts/release.rb builds it; the per-plane files are
    # always TTFs.
    let(:build) do
      Essenfont::Otc::Build.new(cp_map: cp_map, donors: donors,
                                subfont_format: :otf2, partitioner: small_cap_partitioner)
    end

    def build_split_release_set(dir)
      build.call(output_path: File.join(dir, "Essenfont-Regular.otc"))
      records = build.write_per_plane_ttfs(out_dir: dir)
      Essenfont::Release::WoffEncoder.encode(
        out_dir: dir, cache: Essenfont::BuildCache.new(cache_dir: File.join(dir, "cache"))
      )
      records
    end

    it "passes when every face of the OTC is carried by one per-plane file" do
      Dir.mktmpdir("identity-complete-") do |dir|
        records = build_split_release_set(dir)
        expect(records.size).to be > 2

        expect(described_class.completeness_failures(dir)).to be_empty
        expect { described_class.check!(out_dir: dir) }.not_to raise_error
      end
    end

    it "matches faces by their codepoints when every face carries base glyphs from the BMP" do
      Dir.mktmpdir("identity-base-") do |dir|
        otc_path = File.join(dir, "Essenfont-Regular.otc")
        stitcher = Fontisan::Stitcher.new
        donors.each_value { |d| stitcher.add_source(d.label, d.outline_source) }
        # the release OTC gives every face a base repertoire that starts in
        # the BMP; the plane 1 face gets U+0021 first, the same way (a
        # space would not do: its empty outline is dropped from the cmap)
        base_cp, base_info = cp_map.find { |codepoint, _| codepoint == 0x21 }
        stitcher.include_codepoints([base_cp], from: base_info[:label], into: "plane_1")
        cp_map.each { |cp, info| stitcher.include_codepoints([cp], from: info[:label], into: "plane_#{cp >> 16}") }
        stitcher.write_collection(otc_path, format: :otf2)
        { "plane_0" => "BMP", "plane_1" => "SMP" }.each do |subfont, plane|
          stitcher.write_to(File.join(dir, "Essenfont-#{plane}.ttf"), format: :ttf, subfont: subfont)
        end

        faces = [0, 1].map do |index|
          Fontisan::FontLoader.load(otc_path, font_index: index).table("cmap").unicode_mappings.keys
        end
        smp_face = faces.find { |cps| cps.any? { |cp| cp >> 16 == 1 } }
        expect(smp_face.first >> 16).to eq(0)

        expect(described_class.completeness_failures(dir)).to be_empty
      end
    end

    it "fails when one face file of a split plane is missing" do
      Dir.mktmpdir("identity-face-missing-") do |dir|
        records = build_split_release_set(dir)
        dropped = records.find { |r| r[:plane] == "SMP" && r[:face] == 1 }
        FileUtils.rm(dropped[:path])

        messages = described_class.completeness_failures(dir).map(&:message)
        expect(messages.size).to eq(1)
        expect(messages.first)
          .to match(/\AEssenfont-Regular\.otc face \d+ \(plane SMP\), \d+ codepoints, is carried by no per-plane file\z/)
        expect { described_class.check!(out_dir: dir) }
          .to raise_error(Essenfont::Release::IdentityError, /face \d+ \(plane SMP\), \d+ codepoints, is carried by no per-plane file/)
      end
    end

    it "fails when a plane ships no file at all" do
      Dir.mktmpdir("identity-plane-missing-") do |dir|
        records = build_split_release_set(dir)
        bmp_faces = records.count { |r| r[:plane] == "BMP" }
        records.select { |r| r[:plane] == "BMP" }.each { |r| FileUtils.rm(r[:path]) }

        messages = described_class.completeness_failures(dir).map(&:message)
        expect(messages.size).to eq(bmp_faces)
        expect(messages).to all(match(/\AEssenfont-Regular\.otc face \d+ \(plane BMP\), \d+ codepoints, is carried by no per-plane file\z/))
      end
    end

    it "fails when a shipped file matches no face of the OTC" do
      Dir.mktmpdir("identity-extra-") do |dir|
        build_split_release_set(dir)
        extra = File.join(dir, "Essenfont-TIP.ttf")
        stitcher = Fontisan::Stitcher.new
        stitcher.add_source(:donor, donors[:noto_multani].font)
        stitcher.include_codepoints(cp_map.keys.first(3), from: :donor, into: :main)
        stitcher.write_to(extra, format: :ttf, subfont: :main)

        messages = described_class.completeness_failures(dir).map(&:message)
        expect(messages).to include(a_string_matching(/\AEssenfont-TIP\.ttf maps \d+ codepoints matching no face of the OTC\z/))
      end
    end

    it "is skipped when the release holds no OTC" do
      Dir.mktmpdir("identity-no-otc-") do |dir|
        build.write_per_plane_ttfs(out_dir: dir)
        Dir.glob(File.join(dir, "Essenfont-SMP-*.ttf")).each { |p| FileUtils.rm(p) }

        expect(described_class.completeness_failures(dir)).to be_empty
      end
    end
  end
end
