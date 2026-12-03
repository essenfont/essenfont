# frozen_string_literal: true

require "spec_helper"
require "tempfile"

RSpec.describe Essenfont::Manifest do
  let(:manifest_yaml) do
    <<~YAML
      donors:
        - label: noto_sans
          family: Noto Sans
          file: NotoSans-Regular.ttf
          license: OFL-1.1
          sha256: abc123
          covers:
            - Basic_Latin
            - Latin_1_Supplement
          url: https://fonts.google.com/noto
        - label: disabled_donor
          family: Disabled
          file: disabled.ttf
          enabled: false
          covers:
            - Tolong_Siki
        - label: synthetic
          family: Synthetic
          type: code_chart
          block: Tolong-Siki
          covers:
            - Tolong_Siki
    YAML
  end

  let(:collection) do
    Tempfile.create(["manifest", ".yml"]) do |f|
      f.write(manifest_yaml)
      f.close
      described_class.load(path: f.path)
    end
  end

  it "loads all entries from YAML" do
    expect(collection.size).to eq(3)
  end

  describe "#active" do
    it "excludes entries with enabled: false" do
      labels = collection.active.map(&:label)
      expect(labels).to contain_exactly(:noto_sans, :synthetic)
    end
  end

  describe "#find" do
    it "looks up by symbol label" do
      expect(collection.find(:noto_sans).family).to eq("Noto Sans")
    end

    it "looks up by string label" do
      expect(collection.find("noto_sans").family).to eq("Noto Sans")
    end

    it "returns nil for unknown labels" do
      expect(collection.find(:nope)).to be_nil
    end
  end

  describe "#declared_blocks" do
    it "returns the unique union of covers: across all entries" do
      expect(collection.declared_blocks).to contain_exactly(
        "Basic_Latin", "Latin_1_Supplement", "Tolong_Siki"
      )
    end
  end

  describe "Entry" do
    it "exposes typed accessors" do
      e = collection.find(:noto_sans)
      expect(e.label).to eq(:noto_sans)
      expect(e.family).to eq("Noto Sans")
      expect(e.license).to eq("OFL-1.1")
      expect(e.covers).to eq(["Basic_Latin", "Latin_1_Supplement"])
      expect(e.enabled).to eq(true)
    end

    it "marks code_chart entries" do
      expect(collection.find(:synthetic).code_chart?).to be true
      expect(collection.find(:noto_sans).code_chart?).to be false
    end

    it "detects remap presence" do
      expect(collection.find(:noto_sans).remap?).to be false
    end
  end

  describe "license policy" do
    let(:policy_yaml) do
      <<~YAML
        accepted_with_conditions:
          - id: FSung-NC
            donor: "F.G. Wang — FSung"
            restriction: no-commercial-use
            restriction_summary: "Commercial use of FSung-derived glyphs is prohibited."
            statement: |
              現將此成果無條件分享出來
            applies_to: [fsung-m, fsung-2]
        donors:
          - label: fsung-m
            family: Full-Sung
            file: FSung-m.ttf
            license: FSung-NC
            author: "F.G. Wang"
          - label: noto-sans
            family: Noto Sans
            file: NotoSans-Regular.ttf
            license: OFL
      YAML
    end

    let(:policy) do
      Tempfile.create(["policy", ".yml"]) do |f|
        f.write(policy_yaml)
        f.close
        described_class.load(path: f.path)
      end
    end

    it "exposes the accepted_with_conditions licenses as restricted" do
      expect(policy.restricted_licenses).to eq(["FSung-NC"])
      expect(policy.restricted?(policy.find("fsung-m"))).to be true
      expect(policy.restricted?(policy.find("noto-sans"))).to be false
    end

    it "exposes the condition statement and summary" do
      condition = policy.condition_for("FSung-NC")
      expect(condition.statement).to eq("現將此成果無條件分享出來\n")
      expect(condition.restriction_note).to eq("Commercial use of FSung-derived glyphs is prohibited.")
      expect(condition.applies_to).to eq(%w[fsung-m fsung-2])
      expect(policy.condition_for("OFL")).to be_nil
    end

    it "exposes the manifest author on entries" do
      expect(policy.find("fsung-m").author).to eq("F.G. Wang")
      expect(policy.find("noto-sans").author).to be_nil
    end

    it "reads from_hash with the same policy" do
      from_hash = described_class.from_hash(
        "donors" => [{ "label" => "fsung-m", "license" => "FSung-NC", "file" => "FSung-m.ttf" }],
        "accepted_with_conditions" => [{ "id" => "FSung-NC", "restriction" => "no-commercial-use" }]
      )
      expect(from_hash.restricted_licenses).to eq(["FSung-NC"])
      expect(from_hash.condition_for("FSung-NC").restriction_note).to eq("no commercial use")
    end
  end

  it "raises ManifestMissing on a nonexistent file" do
    expect { described_class.load(path: "/nope/manifest.yml") }
      .to raise_error(Essenfont::Otc::Errors::ManifestMissing, /manifest not found/)
  end
end
