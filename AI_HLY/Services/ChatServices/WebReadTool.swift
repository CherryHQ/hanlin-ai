//
//  WebReadTool.swift
//  AI_HLY
//
//  Created by 哆啦好多梦 on 14/3/25.
//

import Foundation
import HLDocuments

func fetchWebPageContent(from urls: [String]) async -> [(url: String, title: String, content: String, icon: String)] {
    var webPageContents: [(url: String, title: String, content: String, icon: String)] = []

    for urlString in urls {
        guard let url = URL(string: urlString) else { continue }
        
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            
            guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                print("Failed to fetch webpage: \(urlString)")
                continue
            }
            
            let page = try HTMLDocument(data: data, encodingName: response.textEncodingName)
            if !page.content.isEmpty {
                webPageContents.append((urlString, page.title ?? fallbackPageTitle, page.content,
                                        page.favicon(relativeTo: response.url ?? url)?.absoluteString ?? ""))
            }
        } catch {
            print("Error fetching webpage content for \(urlString): \(error.localizedDescription)")
        }
    }

    return webPageContents
}

private var fallbackPageTitle: String {
    Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "提供的网页" : "Provided Webpage"
}

func extractTitle(from html: String) -> String {
    HTMLDocument(html).title ?? fallbackPageTitle
}
