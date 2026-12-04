# frozen_string_literal: true

require "spec_helper"

RSpec.describe Essenfont::Release do
  describe ".per_plane_stem" do
    it "reads the stem of a per-plane asset, single-face or split" do
      expect(described_class.per_plane_stem("Essenfont-BMP.ttf")).to eq("BMP")
      expect(described_class.per_plane_stem("Essenfont-SIP-2.woff2")).to eq("SIP-2")
      expect(described_class.per_plane_stem("/release/Essenfont-SIP-12.woff")).to eq("SIP-12")
    end

    it "rejects everything that is not a per-plane asset" do
      expect(described_class.per_plane_stem("Essenfont-Regular.otc")).to be_nil
      expect(described_class.per_plane_stem("Essenfont-Regular.ttf")).to be_nil
      expect(described_class.per_plane_stem("Essenfont-CFF2-Regular.otc")).to be_nil
      expect(described_class.per_plane_stem("Essenfont-plane_16.ttf")).to be_nil
      expect(described_class.per_plane_stem("Essenfont-SIP-.ttf")).to be_nil
      expect(described_class.per_plane_stem("coverage.json")).to be_nil
      expect(described_class.per_plane_stem(nil)).to be_nil
    end
  end

  describe ".per_plane_of" do
    it "reads the plane of a per-plane asset" do
      expect(described_class.per_plane_of("Essenfont-BMP.ttf")).to eq("BMP")
      expect(described_class.per_plane_of("Essenfont-SIP-2.woff2")).to eq("SIP")
      expect(described_class.per_plane_of("Essenfont-Regular.otc")).to be_nil
    end
  end
end
