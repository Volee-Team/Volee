//
//  SupabaseClient.swift
//  Volee
//
//  Created by John Dsouza on 2/18/26.
//

import Supabase
import Foundation

let supabase = SupabaseClient(
  supabaseURL: supabaseBackend.url,
  supabaseKey: supabaseBackend.key
)

/// Production, unless a DEBUG build is launched with VOLEE_SUPABASE_URL and
/// VOLEE_SUPABASE_KEY (the UI tests in CI do this to use a throwaway local
/// Supabase). Release builds can only ever reach production.
private var supabaseBackend: (url: URL, key: String) {
  #if DEBUG
  let env = ProcessInfo.processInfo.environment
  if let url = env["VOLEE_SUPABASE_URL"].flatMap(URL.init(string:)),
     let key = env["VOLEE_SUPABASE_KEY"], !key.isEmpty {
    return (url, key)
  }
  #endif
  return (URL(string: "https://nkkgpoohmndngvivttdc.supabase.co")!,
          "sb_publishable_UIFcRTrzrhEPpY-wflXhAg_3LAsbqej")
}
