# frozen_string_literal: true

require "spec_helper"
require "tmpdir"

RSpec.describe Essenfont::Otc::Build, :integration do
  # Default to the repo's own references/input-fonts, computed relative
  # to the spec file so the path is portable. Override via ENV when
  # running elsewhere.
  let(:donor_dir) do
    ENV.fetch("ESSENFONT_DONOR_DIR",
              File.expand_path("../../../references/input-fonts", __dir__))
  end
  let(:multani_path) { File.join(donor_dir, "NotoSansMultani-Regular.ttf") }
  let(:adlam_path)   { File.join(donor_dir, "NotoSansAdlam-Regular.ttf") }

  let(:donors) do
    {
      noto_multani: Essenfont::Donor::Info.new(label: :noto_multani, font: Fontisan::FontLoader.load(multani_path)),
      noto_adlam:   Essenfont::Donor::Info.new(label: :noto_adlam,   font: Fontisan::FontLoader.load(adlam_path))
    }
  end

  let(:cp_map) do
    multani = donors[:noto_multani].font.table("cmap").unicode_mappings
    adlam = donors[:noto_adlam].font.table("cmap").unicode_mappings.reject { |cp, _| cp < 0x10000 }

    map = {}
    multani.each { |cp, gid| map[cp] = { label: :noto_multani, gid: gid } }
    adlam.each { |cp, gid| map[cp] = { label: :noto_adlam, gid: gid } }
    map
  end

  describe ".new — argument validation" do
    it "rejects non-Hash cp_map" do
      expect { described_class.new(cp_map: [], donors: {}) }
        .to raise_error(ArgumentError, /cp_map must be a Hash/)
    end

    it "rejects non-Hash donors" do
      expect { described_class.new(cp_map: {}, donors: []) }
        .to raise_error(ArgumentError, /donors must be a Hash/)
    end
  end

  describe "#call — end-to-end", :slow do
    before do
      skip "donor fonts missing" unless File.exist?(multani_path) && File.exist?(adlam_path)
    end

    it "partitions by plane, stitches, and writes the collection (default glyf/TTC)" do
      Dir.mktmpdir("build-spec-") do |dir|
        out_path = File.join(dir, "essenfont-test.ttc")
        result = described_class.new(cp_map: cp_map, donors: donors).call(output_path: out_path)

        expect(result).to be_a(Essenfont::Otc::Build::Result)
        expect(result.output_path).to eq(out_path)
        expect(result.bytes).to be > 0
        expect(result.subfont_count).to eq(2)
        expect(result.subfonts.map { |s| s[:name] }).to contain_exactly(:plane_0, :plane_1)

        reader = Fontisan::Collection::Reader.open(out_path)
        expect(reader.face_count).to eq(2)
        reader.stats.each { |s| expect(s.glyph_count).to be <= 65_535 }
      end
    end

    it "produces a smaller file with CFF2 outlines" do
      Dir.mktmpdir("cff2-spec-") do |dir|
        ttc_path = File.join(dir, "out.ttc")
        otc_path = File.join(dir, "out.otc")

        ttc_result = described_class.new(cp_map: cp_map, donors: donors,
                                         subfont_format: :ttf).call(output_path: ttc_path)
        otc_result = described_class.new(cp_map: cp_map, donors: donors,
                                         subfont_format: :otf2).call(output_path: otc_path)

        expect(otc_result.bytes).to be < ttc_result.bytes

        # CFF2 table present in the OTC
        face = Fontisan::FontLoader.load(otc_path, font_index: 0)
        expect(face.has_table?("CFF2")).to be true
      end
    end

    it "uses PartitionStrategy::ByPlane by default" do
      build = described_class.new(cp_map: cp_map, donors: donors)
      expect(build.partitioner).to be_a(Fontisan::Stitcher::PartitionStrategy::ByPlane)
    end

    it "accepts a custom partitioner" do
      custom = Fontisan::Stitcher::PartitionStrategy::ByPlane.new
      build = described_class.new(cp_map: cp_map, donors: donors, partitioner: custom)
      expect(build.partitioner).to be(custom)
    end
  end

  describe "#write_per_plane_ttfs — per-plane identity (essenfont/essenfont#63)" do
    before do
      skip "donor fonts missing" unless File.exist?(multani_path) && File.exist?(adlam_path)
    end

    # nameID → string for one face, read back through fontisan.
    def name_records(path, face_index = 0)
      name = Fontisan::FontLoader.load(path, font_index: face_index,
                                             mode: Fontisan::LoadingModes::METADATA).table("name")
      [0, 1, 2, 4, 5, 6].to_h { |id| [id, name.english_name(id)] }
    end

    it "names each per-plane TTF essenfont <Plane> / essenfont-<Plane> at the project version" do
      Dir.mktmpdir("per-plane-spec-") do |dir|
        build = described_class.new(cp_map: cp_map, donors: donors)
        results = build.write_per_plane_ttfs(out_dir: dir)
        expect(results.map { |r| r[:name] }).to eq(%w[BMP SMP])

        bmp = name_records(File.join(dir, "Essenfont-BMP.ttf"))
        expect(bmp[0]).to eq(Essenfont::Otc::Naming::COPYRIGHT)
        expect(bmp[1]).to eq("essenfont")
        expect(bmp[2]).to eq("Regular")
        expect(bmp[4]).to eq("essenfont BMP")
        expect(bmp[5]).to eq(Essenfont::Otc::Naming.version_record)
        expect(bmp[6]).to eq("essenfont-BMP")

        smp = name_records(File.join(dir, "Essenfont-SMP.ttf"))
        expect(smp[1]).to eq("essenfont")
        expect(smp[4]).to eq("essenfont SMP")
        expect(smp[5]).to eq(Essenfont::Otc::Naming.version_record)
        expect(smp[6]).to eq("essenfont-SMP")
      end
    end

    it "matches the OTC faces' family, subfamily, copyright and version" do
      Dir.mktmpdir("per-plane-otc-spec-") do |dir|
        build = described_class.new(cp_map: cp_map, donors: donors)
        otc_path = File.join(dir, "Essenfont-Regular.otc")
        build.call(output_path: otc_path)
        build.write_per_plane_ttfs(out_dir: dir)

        otc_face = name_records(otc_path)
        plane_face = name_records(File.join(dir, "Essenfont-BMP.ttf"))
        [0, 1, 2, 5].each { |id| expect(plane_face[id]).to eq(otc_face[id]) }
        expect(otc_face[4]).to eq("essenfont Regular")
      end
    end

    it "carries the names into the WOFF and WOFF2 encoded from the TTF" do
      Dir.mktmpdir("per-plane-woff-spec-") do |dir|
        described_class.new(cp_map: cp_map, donors: donors).write_per_plane_ttfs(out_dir: dir)
        cache = Essenfont::BuildCache.new(cache_dir: File.join(dir, "cache"))
        Essenfont::Release::WoffEncoder.encode(out_dir: dir, cache: cache)

        %w[Essenfont-BMP.woff Essenfont-BMP.woff2].each do |file|
          records = name_records(File.join(dir, file))
          expect(records[1]).to eq("essenfont")
          expect(records[4]).to eq("essenfont BMP")
          expect(records[5]).to eq(Essenfont::Otc::Naming.version_record)
          expect(records[6]).to eq("essenfont-BMP")
        end
      end
    end
  end
end
