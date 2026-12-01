import Foundation
import WebKit

/// Serves only the flat, read-only assets shipped in the Python runtime bundle.
final class PythonResources: NSObject, WKURLSchemeHandler {
    static let origin = "hlpy://runtime/"
    static let policy = "default-src 'none'; script-src 'unsafe-eval' 'wasm-unsafe-eval' blob: hlpy:; worker-src blob:; connect-src hlpy:"

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == "runtime", url.pathComponents.count == 2,
              !url.lastPathComponent.contains("/"), !url.lastPathComponent.hasPrefix(".") else {
            task.didFailWithError(URLError(.unsupportedURL))
            return
        }
        do {
            let data: Data
            let mime: String
            if url.path == "/index.html" {
                data = Data("<!doctype html><meta http-equiv=\"Content-Security-Policy\" content=\"\(Self.policy)\"><title>Python</title>".utf8)
                mime = "text/html"
            } else {
                guard let file = Bundle.module.url(forResource: url.lastPathComponent, withExtension: nil, subdirectory: "Pyodide") else {
                    throw URLError(.fileDoesNotExist)
                }
                data = try Data(contentsOf: file, options: .mappedIfSafe)
                switch url.pathExtension {
                case "mjs", "js": mime = "text/javascript"
                case "json": mime = "application/json"
                case "wasm": mime = "application/wasm"
                default: mime = "application/octet-stream"
                }
            }
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": mime, "Content-Length": String(data.count), "Access-Control-Allow-Origin": "*",
                "Content-Security-Policy": Self.policy
            ])!
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        } catch { task.didFailWithError(error) }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    static let worker = #"""
    self.onmessage = async ({data: {source, script}}) => {
        let output = "";
        const write = line => {
            if (output.length < 65536) output = (output + (output ? "\n" : "") + line).slice(0, 65536);
        };
        try {
            const bundledFetch = self.fetch.bind(self);
            self.fetch = (request, options) => {
                const url = new URL(typeof request === "string" || request instanceof URL ? request : request.url, "hlpy://runtime/");
                if (url.protocol !== "hlpy:" || url.host !== "runtime") throw new TypeError("Python runtime is offline");
                return bundledFetch(request, options);
            };
            const { loadPyodide } = await import("hlpy://runtime/pyodide.mjs");
            const py = await loadPyodide({indexURL: "hlpy://runtime/", packageBaseUrl: "hlpy://runtime/",
                stdout: write, stderr: write, env: {MPLBACKEND: "Agg"}});
            await py.loadPackagesFromImports(source, {messageCallback: () => {}, checkIntegrity: true});
            self.postMessage({ready: true});
            let result;
            if (script) {
                const root = "/skill";
                py.FS.mkdirTree(root);
                for (const [name, encoded] of Object.entries(script.files)) {
                    const file = root + "/" + name;
                    py.FS.mkdirTree(file.slice(0, file.lastIndexOf("/")));
                    py.FS.writeFile(file, Uint8Array.from(atob(encoded), ch => ch.charCodeAt(0)));
                }
                py.FS.chdir(root);
                py.globals.set("_hl_argv_json", JSON.stringify([script.path, ...script.args]));
                await py.runPythonAsync("import json, os, runpy, sys\nsys.argv = json.loads(_hl_argv_json)\nsys.path.insert(0, os.path.dirname(os.path.abspath(sys.argv[0])))\n_ = runpy.run_path(sys.argv[0], run_name='__main__')");
            } else { result = await py.runPythonAsync(source); }
            if (result !== undefined && result !== null) write(String(result));
            result?.destroy?.();
            const png = py.runPython(`
    def _hanlin_figure_png():
        import sys
        plt = sys.modules.get("matplotlib.pyplot")
        if plt is None or not plt.get_fignums():
            return None
        import base64, io, warnings
        from matplotlib import MatplotlibDeprecationWarning
        image = io.BytesIO()
        with warnings.catch_warnings():
            warnings.simplefilter("ignore", MatplotlibDeprecationWarning)
            plt.gcf().savefig(image, format="png")
        if image.tell() > 3 * 1024 * 1024:
            raise ValueError("PNG exceeds 3 MiB")
        return base64.b64encode(image.getvalue()).decode("ascii")
    _hanlin_figure_png()
    `);
            self.postMessage({text: output, isError: false, png});
        } catch (error) {
            write(String(error));
            self.postMessage({text: output, isError: true});
        }
    };
    """#
}

public enum PythonRuntime {
    @MainActor public static func run(_ code: String, timeout: Duration = .seconds(30)) async throws -> CodeRuntimeOutput {
        try await WebWorkerRuntime.run(code, timeout: timeout, python: true)
    }
}
