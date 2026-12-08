//
//  SupabaseClient.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Supabase
import Foundation

private let backend = supabaseBackend

let supabase = SupabaseClient(
  supabaseURL: backend.url,
  supabaseKey: backend.key
)

/// Production, unless a DEBUG build is launched with VOLEE_SUPABASE_URL and
/// VOLEE_SUPABASE_KEY (the UI tests in CI do this to use a throwaway local
/// Supabase). Release builds can only ever reach production.
private var supabaseBackend: (url: URL, key: String) {
  #if DEBUG
  let env = ProcessInfo.processInfo.environment
  if let raw = env["VOLEE_SUPABASE_URL"] {
    // Asked for a test backend: never fall back to production.
    guard let url = URL(string: raw), let key = env["VOLEE_SUPABASE_KEY"], !key.isEmpty else {
      fatalError("VOLEE_SUPABASE_URL is set but the URL or VOLEE_SUPABASE_KEY is invalid.")
    }
    return (url, key)
  }
  #endif
  return (URL(string: "https://nkkgpoohmndngvivttdc.supabase.co")!,
          "sb_publishable_UIFcRTrzrhEPpY-wflXhAg_3LAsbqej")
}
