# frozen_string_literal: true

require "spec_helper"

RSpec.describe Essenfont::Otc::Naming do
  it "exposes family, subfamily, copyright constants" do
    expect(described_class::FAMILY).to eq("essenfont")
    expect(described_class::SUBFAMILY).to eq("Regular")
    expect(described_class::COPYRIGHT).to match(/OFL 1.1/)
  end

  it "version_string reads from the VERSION file via Otc::Version" do
    expect(described_class.version_string).to eq(Essenfont::Otc::Version::STRING)
  end

  it "parses version into major/minor from the VERSION file" do
    major, minor = Essenfont::Otc::Version::STRING.split(".").map(&:to_i)
    expect(described_class.version_major).to eq(major)
    expect(described_class.version_minor).to eq(minor)
  end

  it "formats the name-table version record from major.minor" do
    expect(described_class.version_record)
      .to eq("Version #{described_class.version_major}.#{described_class.version_minor}")
    expect(described_class.version_record).not_to eq("Version 0.0")
  end

  it "names collection faces essenfont Regular / essenfont-Regular" do
    expect(described_class.full_name).to eq("essenfont Regular")
    expect(described_class.postscript_name).to eq("essenfont-Regular")
  end

  it "names a single-plane export essenfont <Plane> / essenfont-<Plane>" do
    expect(described_class.full_name("BMP")).to eq("essenfont BMP")
    expect(described_class.postscript_name("BMP")).to eq("essenfont-BMP")
    expect(described_class.postscript_name("SIP")).to eq("essenfont-SIP")
    expect(described_class.postscript_name("SIP")).to match(/\A\S+\z/)
  end

  it "names one face of a split plane essenfont <Plane> <n> / essenfont-<Plane>-<n>" do
    expect(described_class.face_stem("SIP")).to eq("SIP")
    expect(described_class.face_stem("SIP", 2)).to eq("SIP-2")
    expect(described_class.full_name("SIP", 2)).to eq("essenfont SIP 2")
    expect(described_class.postscript_name("SIP", 2)).to eq("essenfont-SIP-2")
    expect(described_class.postscript_name("SIP", 2)).to match(/\A\S+\z/)
  end
end
