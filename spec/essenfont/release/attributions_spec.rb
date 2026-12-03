# frozen_string_literal: true

require "spec_helper"

RSpec.describe Essenfont::Release::Attributions do
  let(:markdown) do
    <<~MD
      # Donor Font Attributions

      Intro prose before the first section.

      ## FSung (Full-Sung) — Taiwan 全宋體

      | Field | Value |
      |---|---|
      | **Font family** | Full-Sung (FSung) |
      | **Author** | F.G. Wang (fgwang.blogspot.com) |
      | **License** | **Custom NON-COMMERCIAL share + use.** NOT OFL. |
      | **License statement (zh)** | 現將此成果無條件分享出來 |
      | **Files** | FSung-m.ttf (BMP), FSung-2.ttf (SIP), FSung-X.ttf (Plane 3) |

      **License and redistribution note (important):**

      FSung's license is a custom non-commercial share + use grant from
      F.G. Wang — it is **NOT OFL**.

      essenfont embeds FSung-derived glyphs.

      ## Noto Serif Tangut

      | Field | Value |
      |---|---|
      | **Font family** | Noto Serif Tangut |
      | **Author** | Google (Noto Project) |
      | **File** | NotoSerifTangut-Regular.otf |
      | **Note** | Replaces Noto Sans Tangut. |
    MD
  end

  let(:attributions) { described_class.new(markdown: markdown) }

  it "parses one record per ## section" do
    expect(attributions.records.map(&:family)).to eq(["FSung (Full-Sung) — Taiwan 全宋體", "Noto Serif Tangut"])
  end

  it "exposes the table rows as labelled fields with markup stripped" do
    fsung = attributions.find_by_family("FSung (Full-Sung) — Taiwan 全宋體")
    expect(fsung.fields["Author"]).to eq("F.G. Wang (fgwang.blogspot.com)")
    expect(fsung.fields["License statement (zh)"]).to eq("現將此成果無條件分享出來")
    expect(fsung.author).to eq("F.G. Wang (fgwang.blogspot.com)")
    expect(fsung.source).to be_nil
  end

  it "keeps the prose after the table, paragraph breaks included" do
    fsung = attributions.find_by_family("FSung (Full-Sung) — Taiwan 全宋體")
    expect(fsung.note).to start_with("**License and redistribution note (important):**")
    expect(fsung.note.split("\n\n").size).to eq(3)
    expect(fsung.note).to include("NOT OFL")
  end

  it "finds a record by any font file it lists" do
    expect(attributions.find_by_file("FSung-2.ttf").family).to include("FSung")
    expect(attributions.find_by_file("fsung-x.ttf").family).to include("FSung")
    expect(attributions.find_by_file("NotoSerifTangut-Regular.otf").family).to eq("Noto Serif Tangut")
    expect(attributions.find_by_file("Unknown.ttf")).to be_nil
    expect(attributions.find_by_file("")).to be_nil
  end

  it "reads the repository's ATTRIBUTIONS.md and locates the FSung record" do
    real = described_class.load
    fsung = real.find_by_file("FSung-m.ttf")
    expect(fsung.family).to include("FSung")
    expect(fsung.fields["License statement (zh)"]).to include("請勿用做任何形式的商業營利行為")
    expect(fsung.note).to include("NOT OFL")
    expect(real.find_by_file("NotoSans-Regular.ttf").author).to eq("Google + Monotype + Adobe")
  end

  it "yields no records for a missing file" do
    expect(described_class.load("/nope/ATTRIBUTIONS.md").records).to be_empty
  end
end
