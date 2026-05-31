import Foundation

/// Reduces a full URL string to a stable base-domain key, e.g.
///     "https://www.github.com/foo/bar?q=1#y" → "github.com"
///     "docs.github.com"                       → "github.com"
///     "https://www.youtube.com/watch?v=abc"   → "youtube.com"
///
/// Heuristic, not Public-Suffix-List aware: takes the last two host
/// segments, which is correct for every domain the design doc cares
/// about (all 2-part .com). Multi-part eTLDs like .co.uk are out of
/// scope until categorization extends past the static list.
enum URLNormalizer {
    static func baseDomain(from raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }

        // Add a scheme so URLComponents accepts bare "github.com" strings.
        let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed

        guard let comps = URLComponents(string: candidate),
              let hostLower = comps.host?.lowercased(),
              !hostLower.isEmpty else {
            return nil
        }

        let parts = hostLower.split(separator: ".")
        if parts.count <= 2 {
            return hostLower.hasPrefix("www.")
                ? String(hostLower.dropFirst(4))
                : hostLower
        }
        return parts.suffix(2).joined(separator: ".")
    }
}
