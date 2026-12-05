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

    it "counts every face of a split plane, which ships one file per face (#64, #72)" do
      Dir.mktmpdir("coverage-split-spec-") do |dir|
        build_release_set(dir, partitioner: small_cap_partitioner)
        otc_path = File.join(dir, "Essenfont-Regular.otc")
        reader = Fontisan::Collection::Reader.open(otc_path)
        otc_union = reader.cmap_union
        per_plane_union = Essenfont::Release::WoffEncoder.per_plane_ttfs(dir)
                                                         .flat_map { |p| Fontisan::FontLoader.load(p).table("cmap").unicode_mappings.keys }
        # With one file per face the per-plane files carry the whole OTC.
        expect(per_plane_union.size).to eq(otc_union.size)

        manifest = described_class.build(out_dir: dir)

        expect(manifest[:otc_face_count]).to be > Essenfont::Release::PLANES.size
        expect(manifest[:total_codepoints]).to eq(otc_union.size)
        expect(manifest[:subfonts].sum { |s| s[:face_count] }).to eq(manifest[:otc_face_count])
      end
    end

    it "lists every file of a split plane with its own URLs" do
      Dir.mktmpdir("coverage-split-files-spec-") do |dir|
        build_release_set(dir, partitioner: small_cap_partitioner)
        Essenfont::Release::WoffEncoder.encode(
          out_dir: dir, cache: Essenfont::BuildCache.new(cache_dir: File.join(dir, "cache"))
        )
        reader = Fontisan::Collection::Reader.open(File.join(dir, "Essenfont-Regular.otc"))
        faces_per_plane = reader.each_face.map { |f| f.table("cmap").unicode_mappings.keys.first >> 16 }
                                .tally

        manifest = described_class.build(out_dir: dir)

        manifest[:subfonts].each do |subfont|
          files = subfont[:files]
          expect(files.size).to eq(faces_per_plane[subfont[:plane]])
          expect(subfont[:face_count]).to eq(files.size)
          expect(files.map { |f| f[:name] }).to eq(files.map { |f| f[:name] }.sort)
          files.each do |file|
            expect(file[:plane]).to eq(subfont[:name])
            expect(file).to include(ttf_url: "Essenfont-#{file[:name]}.ttf",
                                    woff_url: "Essenfont-#{file[:name]}.woff",
                                    woff2_url: "Essenfont-#{file[:name]}.woff2")
          end
        end

        split = manifest[:subfonts].find { |s| s[:face_count] > 1 }
        expect(split[:files].map { |f| f[:name] }).to eq(
          (1..split[:face_count]).map { |n| "#{split[:name]}-#{n}" }
        )
        expect(split).not_to include(:ttf_url, :woff_url, :woff2_url)
      end
    end

    it "attributes each face to the plane of the file that carries it" do
      Dir.mktmpdir("coverage-base-spec-") do |dir|
        # The release OTC gives every face a base repertoire that starts in
        # the BMP, so the first codepoint would place every face there.
        stitcher = Fontisan::Stitcher.new
        donors.each_value { |d| stitcher.add_source(d.label, d.outline_source) }
        base_cp, base_info = cp_map.find { |codepoint, _| codepoint == 0x21 }
        stitcher.include_codepoints([base_cp], from: base_info[:label], into: "plane_1")
        cp_map.each { |cp, info| stitcher.include_codepoints([cp], from: info[:label], into: "plane_#{cp >> 16}") }
        stitcher.write_collection(File.join(dir, "Essenfont-Regular.otc"), format: :otf2)
        { "plane_0" => "BMP", "plane_1" => "SMP" }.each do |subfont, plane|
          stitcher.write_to(File.join(dir, "Essenfont-#{plane}.ttf"), format: :ttf, subfont: subfont)
        end
        glyphs = %w[BMP SMP].to_h do |plane|
          [plane, Fontisan::FontLoader.load(File.join(dir, "Essenfont-#{plane}.ttf")).table("maxp").num_glyphs]
        end

        bmp, smp = described_class.build(out_dir: dir)[:subfonts]

        expect(bmp[:face_count]).to eq(1)
        expect(bmp[:glyph_count]).to eq(glyphs["BMP"])
        expect(smp[:face_count]).to eq(1)
        expect(smp[:glyph_count]).to eq(glyphs["SMP"])
      end
    end

    it "describes each plane's subfonts and keeps the shipped per-plane file references" do
      Dir.mktmpdir("coverage-planes-spec-") do |dir|
        build_release_set(dir)
        Essenfont::Release::WoffEncoder.encode(
          out_dir: dir, cache: Essenfont::BuildCache.new(cache_dir: File.join(dir, "cache"))
        )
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
        expect(bmp[:files]).to eq([{ plane: "BMP", name: "BMP", ttf_url: "Essenfont-BMP.ttf",
                                     woff_url: "Essenfont-BMP.woff", woff2_url: "Essenfont-BMP.woff2" }])
        expect(smp[:codepoint_count]).to eq(per_face[1].size)
        expect(smp[:ttf_url]).to eq("Essenfont-SMP.ttf")
      end
    end

    it "references a WOFF/WOFF2 URL only when that file is shipped" do
      Dir.mktmpdir("coverage-ttf-only-spec-") do |dir|
        build_release_set(dir)

        bmp = described_class.build(out_dir: dir)[:subfonts].first

        expect(bmp).to include(ttf_url: "Essenfont-BMP.ttf")
        expect(bmp).not_to include(:woff_url, :woff2_url)
        expect(bmp[:files]).to eq([{ plane: "BMP", name: "BMP", ttf_url: "Essenfont-BMP.ttf" }])
      end
    end

    it "omits the file references when the per-plane TTF is not shipped" do
      Dir.mktmpdir("coverage-otc-only-spec-") do |dir|
        build_release_set(dir)
        FileUtils.rm(Dir.glob(File.join(dir, "Essenfont-*.ttf")))

        manifest = described_class.build(out_dir: dir)

        expect(manifest[:subfonts].map { |s| s[:name] }).to eq(%w[BMP SMP])
        manifest[:subfonts].each do |s|
          expect(s).not_to include(:ttf_url, :woff_url, :woff2_url)
          expect(s[:files]).to be_empty
        end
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
