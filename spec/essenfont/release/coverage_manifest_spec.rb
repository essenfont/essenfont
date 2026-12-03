# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "tmpdir"

RSpec.describe Essenfont::Release::CoverageManifest do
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

  # A plane that overflows the cap is split across several faces, as in
  # the real build (SIP spans six OTC faces).
  let(:small_cap_partitioner) do
    Class.new(Fontisan::Stitcher::PartitionStrategy::ByPlane) do
      def call(cp_map, cap: 20) = super
    end.new
  end

  before do
    skip "donor fonts missing" unless File.exist?(multani_path) && File.exist?(adlam_path)
  end

  def build_release_set(dir, partitioner: nil)
    options = { cp_map: cp_map, donors: donors, subfont_format: :otf2 }
    options[:partitioner] = partitioner if partitioner
    build = Essenfont::Otc::Build.new(**options)
    build.call(output_path: File.join(dir, "Essenfont-Regular.otc"))
    build.write_per_plane_ttfs(out_dir: dir)
  end

  describe ".build with an OTC" do
    it "reports the union of every face's cmap, not the per-plane TTF sum" do
      Dir.mktmpdir("coverage-spec-") do |dir|
        build_release_set(dir)
        reader = Fontisan::Collection::Reader.open(File.join(dir, "Essenfont-Regular.otc"))
        union = reader.cmap_union

        manifest = described_class.build(out_dir: dir)

        expect(manifest[:otc_face_count]).to eq(reader.face_count)
        expect(manifest[:total_codepoints]).to eq(union.size)
        expect(manifest[:total_assigned]).to eq(Essenfont::UcodeRef.assigned_count)
        expect(manifest[:coverage_percent])
          .to eq((union.size.to_f / Essenfont::UcodeRef.assigned_count * 100).round(2))
        expect(manifest[:subfonts].sum { |s| s[:codepoint_count] }).to eq(union.size)
      end
    end

    it "counts codepoints of faces a per-plane file does not carry (essenfont/essenfont#64)" do
      Dir.mktmpdir("coverage-split-spec-") do |dir|
        build_release_set(dir, partitioner: small_cap_partitioner)
        otc_path = File.join(dir, "Essenfont-Regular.otc")
        otc_union = Fontisan::Collection::Reader.open(otc_path).cmap_union
        per_plane_union = Dir.glob(File.join(dir, "Essenfont-*.ttf"))
                             .flat_map { |p| Fontisan::FontLoader.load(p).table("cmap").unicode_mappings.keys }
                             .uniq
        # Premise of the issue: the per-plane files carry less than the OTC.
        expect(per_plane_union.size).to be < otc_union.size

        manifest = described_class.build(out_dir: dir)

        expect(manifest[:otc_face_count]).to be > Essenfont::Release::PLANES.size
        expect(manifest[:total_codepoints]).to eq(otc_union.size)
        expect(manifest[:subfonts].sum { |s| s[:face_count] }).to eq(manifest[:otc_face_count])
      end
    end

    it "describes each plane's subfonts and keeps the shipped per-plane file references" do
      Dir.mktmpdir("coverage-planes-spec-") do |dir|
        build_release_set(dir)
        otc_path = File.join(dir, "Essenfont-Regular.otc")
        reader = Fontisan::Collection::Reader.open(otc_path)
        per_face = reader.each_face.map { |f| f.table("cmap").unicode_mappings.keys }

        manifest = described_class.build(out_dir: dir)
        bmp, smp = manifest[:subfonts]

        expect(manifest[:subfonts].map { |s| s[:name] }).to eq(%w[BMP SMP])
        expect(bmp[:plane]).to eq(0)
        expect(bmp[:range]).to eq("U+0000-FFFF")
        expect(bmp[:codepoint_count]).to eq(per_face[0].size)
        expect(bmp[:glyph_count]).to eq(reader.stats[0].glyph_count)
        expect(bmp[:face_count]).to eq(1)
        expect(bmp).to include(ttf_url: "Essenfont-BMP.ttf", woff_url: "Essenfont-BMP.woff",
                               woff2_url: "Essenfont-BMP.woff2")
        expect(smp[:codepoint_count]).to eq(per_face[1].size)
        expect(smp[:ttf_url]).to eq("Essenfont-SMP.ttf")
      end
    end

    it "omits the file references when the per-plane TTF is not shipped" do
      Dir.mktmpdir("coverage-otc-only-spec-") do |dir|
        build_release_set(dir)
        FileUtils.rm(Dir.glob(File.join(dir, "Essenfont-*.ttf")))

        manifest = described_class.build(out_dir: dir)

        expect(manifest[:subfonts].map { |s| s[:name] }).to eq(%w[BMP SMP])
        manifest[:subfonts].each { |s| expect(s).not_to include(:ttf_url, :woff_url, :woff2_url) }
      end
    end
  end

  describe ".build without an OTC" do
    it "falls back to the per-plane TTFs' cmaps" do
      Dir.mktmpdir("coverage-ttf-spec-") do |dir|
        Essenfont::Otc::Build.new(cp_map: cp_map, donors: donors).write_per_plane_ttfs(out_dir: dir)
        files_union = Dir.glob(File.join(dir, "Essenfont-*.ttf"))
                         .flat_map { |p| Fontisan::FontLoader.load(p).table("cmap").unicode_mappings.keys }
                         .uniq

        manifest = described_class.build(out_dir: dir)

        expect(manifest[:otc_size_bytes]).to be_nil
        expect(manifest[:otc_face_count]).to be_nil
        expect(manifest[:total_codepoints]).to eq(files_union.size)
      end
    end
  end

  describe ".emit" do
    it "writes the same manifest as JSON" do
      Dir.mktmpdir("coverage-emit-spec-") do |dir|
        build_release_set(dir)
        manifest = described_class.emit(out_dir: dir)

        written = JSON.parse(File.read(File.join(dir, "coverage.json")))
        expect(written["total_codepoints"]).to eq(manifest[:total_codepoints])
        expect(written["subfonts"].map { |s| s["name"] }).to eq(%w[BMP SMP])
      end
    end
  end
end
