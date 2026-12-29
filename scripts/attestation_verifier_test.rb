# frozen_string_literal: true

# Verifier-level tests for Homebrew 7.0.22's Sigstore bottle attestation check.
# Run with: brew ruby attestation_verifier_test.rb
#
# Uses the same entry points the installer uses:
#   Homebrew::Attestation.check_formula_attestation (installer's check)
#   Homebrew::Attestation.verify_bottle_bundles      (policy/subject binding)
require "attestation"
require "json"

formula = Formula["hello"]
bottle = formula.bottle
digest = bottle.resource.checksum.hexdigest
filename = bottle.filename

puts "formula:        #{formula.full_name} #{formula.version}"
puts "bottle file:    #{filename}"
puts "bottle sha256:  #{digest}"
puts

# Case 1 (positive): the exact call the installer makes.
begin
  result = Homebrew::Attestation.check_formula_attestation(bottle)
  ts = result.dig("verificationResult", "verifiedTimestamps", 0, "timestamp")
  subjects = result.dig("verificationResult", "statement", "subject") || []
  mine = subjects.find { |s| s["name"] == filename.to_s }
  puts "CASE1 installer entry point (check_formula_attestation): PASS"
  puts "      Rekor integrated time: #{ts}"
  puts "      subject for this bottle: #{mine.inspect}"
rescue => e
  puts "CASE1 installer entry point: UNEXPECTED FAILURE #{e.class}: #{e.message}"
end
puts

bundle = bottle.attestation_bundle
puts "bundle bytes: #{bundle&.bytesize}"
puts

def attempt(label)
  yield
  puts "#{label}: UNEXPECTED PASS (verification did not reject)"
rescue Homebrew::Attestation::InvalidAttestationError => e
  puts "#{label}: correctly REJECTED - #{e.message.lines.first.strip}"
rescue => e
  puts "#{label}: rejected with other error #{e.class}: #{e.message.lines.first.strip}"
end

# Case 2 (negative): flip one character of the DSSE signature.
parsed = JSON.parse(bundle)
sig = parsed.dig("dsseEnvelope", "signatures", 0, "sig")
tampered_sig = sig.dup
tampered_sig[10] = tampered_sig[10] == "A" ? "B" : "A"
parsed["dsseEnvelope"]["signatures"][0]["sig"] = tampered_sig
attempt("CASE2 tampered DSSE signature") do
  Homebrew::Attestation.verify_bottle_bundles([JSON.generate(parsed)], digest, filename,
                                              Homebrew::Attestation::HOMEBREW_CORE_REPO)
end

# Case 3 (negative): correct bundle, wrong bottle digest.
attempt("CASE3 wrong bottle digest") do
  Homebrew::Attestation.verify_bottle_bundles([bundle], "0" * 64, filename,
                                              Homebrew::Attestation::HOMEBREW_CORE_REPO)
end

# Case 4 (negative): correct bundle and digest, wrong signing-repository policy.
attempt("CASE4 wrong signing-repo policy (homebrew-cask)") do
  Homebrew::Attestation.verify_bottle_bundles([bundle], digest, filename, "Homebrew/homebrew-cask")
end

# Case 5 (negative): no bundle at all.
attempt("CASE5 empty bundle list") do
  Homebrew::Attestation.verify_bottle_bundles([], digest, filename,
                                              Homebrew::Attestation::HOMEBREW_CORE_REPO)
end

# Case 6 (negative): tamper with the in-toto payload (subject name) inside the DSSE envelope.
parsed2 = JSON.parse(bundle)
payload = JSON.parse(parsed2["dsseEnvelope"]["payload"].unpack1("m"))
payload["subject"][0]["name"] = "evil--9.9.9.x86_64_linux.bottle.tar.gz"
parsed2["dsseEnvelope"]["payload"] = [JSON.generate(payload)].pack("m0")
attempt("CASE6 tampered in-toto payload") do
  Homebrew::Attestation.verify_bottle_bundles([JSON.generate(parsed2)], digest, filename,
                                              Homebrew::Attestation::HOMEBREW_CORE_REPO)
end
