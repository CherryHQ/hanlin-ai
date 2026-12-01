/// One provider round; the caller owns tool execution and conversation state.
public protocol ModelProviderClient {
    associatedtype Request
    associatedtype Format
    var apiFormat: Format { get }
    func streamCompletion(_ request: Request) -> AsyncThrowingStream<ModelStreamEvent, Error>
}
