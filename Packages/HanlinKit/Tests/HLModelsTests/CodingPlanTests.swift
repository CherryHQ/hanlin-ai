import Foundation
import Testing
@testable import HLModels

@Test func miniMaxPlanQuotaParsesExplicitAndDerivedRemains() throws {
    let payload = Data("""
    {
      "base_resp": { "status_code": 0, "status_msg": "success" },
      "model_remains": [
        {
          "model_name": "MiniMax-M3",
          "current_interval_total_count": 300,
          "current_interval_remaining_count": 215,
          "remains_time": 7200000
        },
        {
          "model_name": "MiniMax-M3.1-Flash",
          "current_interval_total_count": 500,
          "current_interval_usage_count": 120
        }
      ]
    }
    """.utf8)

    let remains = try MiniMaxPlanQuota.parse(payload)
    #expect(remains.count == 2)
    #expect(remains[0] == MiniMaxPlanQuota.ModelRemain(modelName: "MiniMax-M3", totalCount: 300, remainingCount: 215, remainsTimeMs: 7_200_000))
    #expect(remains[1] == MiniMaxPlanQuota.ModelRemain(modelName: "MiniMax-M3.1-Flash", totalCount: 500, remainingCount: 380, remainsTimeMs: nil))
    #expect(MiniMaxPlanQuota.formatSummary(remains) == "MiniMax-M3: 215/300 · MiniMax-M3.1-Flash: 380/500")

    let errorPayload = Data(#"{"base_resp":{"status_code":1004,"status_msg":"invalid token"}}"#.utf8)
    #expect(throws: MiniMaxPlanQuota.Failure.apiError(1004, "invalid token")) {
        _ = try MiniMaxPlanQuota.parse(errorPayload)
    }

    let endpoint = MiniMaxPlanQuota.endpoint(from: URL(string: "https://api.minimax.cn/anthropic/v1/messages"))
    #expect(endpoint?.absoluteString == "https://api.minimax.cn/v1/token_plan/remains")
}

@Test func codingPlanProvidersBuildExpectedAnthropicRequests() throws {
    let zhipuReq = try AnthropicMessages.request(
        endpoint: URL(string: "https://open.bigmodel.cn/api/anthropic/v1/messages")!,
        key: "zhipu-plan-key",
        model: "glm-5",
        messages: [["role": "user", "content": "hi"]],
        tools: [],
        maxTokens: 1024,
        temperature: 0.7,
        topP: 0,
        thinking: false,
        effort: 0,
        company: "ZHIPU_CODING"
    )
    #expect(zhipuReq.url?.absoluteString == "https://open.bigmodel.cn/api/anthropic/v1/messages")
    #expect(zhipuReq.value(forHTTPHeaderField: "x-api-key") == "zhipu-plan-key")

    let miniMaxReq = try AnthropicMessages.request(
        endpoint: URL(string: "https://api.minimax.cn/anthropic/v1/messages")!,
        key: "sk-cp-test",
        model: "MiniMax-M3",
        messages: [["role": "user", "content": "hi"]],
        tools: [],
        maxTokens: 1024,
        temperature: 0.7,
        topP: 0,
        thinking: false,
        effort: 0,
        company: "MINIMAX_MPLAN"
    )
    #expect(miniMaxReq.url?.absoluteString == "https://api.minimax.cn/anthropic/v1/messages")
    #expect(miniMaxReq.value(forHTTPHeaderField: "Authorization") == "Bearer sk-cp-test")
}
