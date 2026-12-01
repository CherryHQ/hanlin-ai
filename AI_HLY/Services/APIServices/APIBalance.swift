//
//  APIBalance.swift
//  AI_Hanlin
//
//  Created by 哆啦好多梦 on 24/3/25.
//

import Foundation

func fetchDeepSeekBalance(token: String) async throws -> Double {
    guard let url = URL(string: "https://api.deepseek.com/user/balance") else {
        throw URLError(.badURL)
    }

    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

    let (data, _) = try await URLSession.shared.data(for: request)

    let decoded = try JSONDecoder().decode(DeepSeekBalanceResponse.self, from: data)
    if let cny = decoded.balance_infos.first(where: { $0.currency == "CNY" }),
       let value = Double(cny.total_balance) {
        return value
    } else {
        throw NSError(domain: "NoCNYBalance", code: 0)
    }
}

private struct DeepSeekBalanceResponse: Codable {
    let is_available: Bool
    let balance_infos: [DeepSeekBalanceInfo]
}

private struct DeepSeekBalanceInfo: Codable {
    let currency: String
    let total_balance: String
    let granted_balance: String
    let topped_up_balance: String
}
