# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "tmpdir"
require "json"

RSpec.describe Essenfont::Release::NpmPackage do
  subject(:build) { described_class.build(out_dir: out_dir) }

  let(:out_dir) do
    dir = Dir.mktmpdir("essenfont-npm")
    FileUtils.cp_r("#{fixture_dir}/.", dir)
    dir
  end

  # A release output directory in miniature: one per-plane WOFF2, the OTC
  # the sha256 is taken from, and the two records the release pipeline
  # emits before the npm step.
  let(:fixture_dir) do
    dir = Dir.mktmpdir("essenfont-release")
    File.write(File.join(dir, "Essenfont-BMP.woff2"), "woff2-bytes")
    File.write(File.join(dir, "Essenfont-Regular.otc"), "otc-bytes")
    File.write(File.join(dir, "provenance.json"),
               JSON.generate(essenfont_version: "9.9.9", donor_count: 7))
    File.write(File.join(dir, "coverage.json"), JSON.generate(total_codepoints: 1234))
    dir
  end

  let(:npm_dir) { File.join(out_dir, "npm") }
  let(:package_json) { JSON.parse(File.read(File.join(npm_dir, "package.json"))) }
  let(:metadata_json) { JSON.parse(File.read(File.join(npm_dir, "metadata.json"))) }

  it "emits the metadata export from the release records" do
    build

    expect(metadata_json).to eq(
      "version" => "9.9.9",
      "donorCount" => 7,
      "charCount" => 1234,
      "sha256" => Digest::SHA256.file(File.join(out_dir, "Essenfont-Regular.otc")).hexdigest
    )
  end

  it "exposes the metadata through the package entry point" do
    build

    entry = File.read(File.join(npm_dir, "index.js"))
    expect(entry).to include('require("./metadata.json")')
    expect(entry).to include("module.exports = { metadata };")

    expect(package_json["main"]).to eq("index.js")
    expect(package_json["exports"]["."]).to eq("./index.js")
    expect(package_json["files"]).to include("index.js", "metadata.json")
  end

  it "keeps the CSS and font staging as before" do
    build

    expect(package_json["style"]).to eq("css/all.css")
    expect(package_json["exports"]["./css/*"]).to eq("./css/*")
    expect(File.exist?(File.join(npm_dir, "css", "essenfont-bmp.css"))).to be(true)
    expect(File.exist?(File.join(npm_dir, "css", "all.css"))).to be(true)
    expect(File.exist?(File.join(npm_dir, "fonts", "Essenfont-BMP.woff2"))).to be(true)
  end

  it "ships every part of a split plane, one rule per part" do
    File.write(File.join(out_dir, "Essenfont-SIP-1.woff2"), "woff2-bytes")
    File.write(File.join(out_dir, "Essenfont-SIP-2.woff2"), "woff2-bytes")
    build

    expect(Dir.children(File.join(npm_dir, "fonts")).sort)
      .to eq(%w[Essenfont-BMP.woff2 Essenfont-SIP-1.woff2 Essenfont-SIP-2.woff2])
    css = File.read(File.join(npm_dir, "css", "essenfont-sip.css"))
    expect(css.scan("@font-face").size).to eq(2)
    expect(css).to include("url('../fonts/Essenfont-SIP-1.woff2')",
                           "url('../fonts/Essenfont-SIP-2.woff2')")
    all_css = File.read(File.join(npm_dir, "css", "all.css"))
    expect(all_css).to include("essenfont-bmp.css", "essenfont-sip.css")
    expect(all_css).not_to include("essenfont-smp.css")
    expect(File.exist?(File.join(npm_dir, "css", "essenfont-smp.css"))).to be(false)
  end

  it "gives each part of a split plane the span of its own cmap" do
    donor_dir = ENV.fetch("ESSENFONT_DONOR_DIR",
                          File.expand_path("../../../references/input-fonts", __dir__))
    multani = File.join(donor_dir, "NotoSansMultani-Regular.ttf")
    skip "donor fonts missing" unless File.exist?(multani)

    font = Fontisan::FontLoader.load(multani)
    stitcher = Fontisan::Stitcher.new
    stitcher.add_source(:donor, font)
    smp = font.table("cmap").unicode_mappings.keys.select { |cp| cp >> 16 == 1 }.sort
    stitcher.include_codepoints(smp.first(3), from: :donor, into: :main)
    stitcher.write_to(File.join(out_dir, "Essenfont-SMP-1.ttf"), format: :ttf, subfont: :main)
    File.write(File.join(out_dir, "Essenfont-SMP-1.woff2"), "woff2-bytes")
    cps = Fontisan::FontLoader.load(File.join(out_dir, "Essenfont-SMP-1.ttf"))
                              .table("cmap").unicode_mappings.keys

    build

    expect(File.read(File.join(npm_dir, "css", "essenfont-smp.css")))
      .to include("unicode-range: U+#{format('%X', cps.min)}-U+#{format('%X', cps.max)};")
  end

  it "documents the metadata export in the staged README" do
    build

    readme = File.read(File.join(npm_dir, "README.md"))
    expect(readme).to include("const { metadata } = require('essenfont');")
  end

  it "names the release records it is missing" do
    FileUtils.rm(File.join(out_dir, "coverage.json"))

    expect { build }.to raise_error(
      ArgumentError,
      %r{coverage\.json \(codepoint count\) missing; run scripts/release\.rb first}
    )
  end
end
