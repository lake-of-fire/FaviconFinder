//
//  FaviconFinder.swift
//  FaviconFinder
//
//  Created by William Lumley on 16/10/19.
//  Copyright © 2019 William Lumley. All rights reserved.
//

import Foundation

/// `FaviconFinder` is responsible for locating favicons from a given website URL.
///
/// It manages the process of searching for favicons across different sources such as HTML, raw files,
/// and Web Application Manifest files.
public final class FaviconFinder: @unchecked Sendable {

    // MARK: - Properties

    /// The URL of the site we're trying to extract the Favicon from.
    private let url: URL

    /// Configuration object containing preferences and settings for the favicon search.
    private let configuration: FaviconFinder.Configuration

    /// Synchronizes access to `currentTask` and `currentTaskToken`.
    private let taskLock = NSLock()

    /// The current task used to fetch favicon URLs. Can be cancelled if needed.
    private var currentTask: Task<[FaviconURL], Error>?
    private var currentTaskToken: UUID?

    // MARK: - Lifecycle

    /// Initializes a new instance of `FaviconFinder`.
    ///
    /// - Parameters:
    ///   - url: The URL of the website where the favicon will be searched for.
    ///   - configuration: The configuration settings for the search. Defaults to `.defaultConfiguration`.
    ///
    public init(
        url: URL,
        configuration: FaviconFinder.Configuration = .defaultConfiguration
    ) {
        self.url = url
        self.configuration = configuration
    }

}

// MARK: - Public

public extension FaviconFinder {

    /// Initiates the search for favicon URLs using available sources.
    ///
    /// - Important: If the user has set a source preference in the configuration,
    /// that source will be prioritized first.
    ///
    /// - Returns: An array of `FaviconURL` instances representing the locations of the favicons found.
    ///
    /// - Throws: Throws a `FaviconError.failedToFindFavicon` if no favicons could be found.
    /// - Throws: A `CancellationError` if the task is cancelled by the user.
    ///
    func fetchFaviconURLs() async throws -> [FaviconURL] {
        try Task.checkCancellation()

        // Copy configuration and url for outside of the Task
        let config = self.configuration
        let url = self.url

        let taskToken = UUID()
        // Create a new task for fetching favicon URLs
        let task = Task<[FaviconURL], Error> {
            try Task.checkCancellation()

            // All of the sources we'll use to search for our favicon
            // Get the users preferred source and move it to the front of the queue
            let preferredSource = config.preferredSource

            // If this is a mock run, just do that
            if preferredSource == .mock {
                let finder = preferredSource.finder(url: url, configuration: config)
                return try await finder.find()
            }

            let sources = FaviconSourceType.allCases.movingElementToFront(preferredSource)

            // Iterate through each source, trying to find the favicon
            // in each source until we find it.
            for source in sources {
                try Task.checkCancellation()
                print("Using source: [\(source)]")
                do {
                    let finder = source.finder(url: url, configuration: config)
                    let faviconURLs = try await finder.find()
                    return faviconURLs
                } catch is CancellationError {
                    // The user has cancelled this, let's bubble this up
                    throw CancellationError()
                } catch let error as NSError {
                    // Check if the error is a URL cancellation error
                    // Map this to Swift's `CancellationError`s
                    if error.isCancelled {
                        throw CancellationError()
                    } else {
                        print("Failed to find Favicon [\(error)]. Trying next source type.")
                    }
                } catch {
                    print("Failed to find Favicon [\(error)]. Trying next source type.")
                }
            }

            throw FaviconError.failedToFindFavicon
        }

        // Cancel any previous task after atomically installing the new one
        let previousTask = self.replaceCurrentTask(task, token: taskToken)
        previousTask?.cancel()

        defer {
            self.clearCurrentTask(ifMatching: taskToken)
        }

        // Propagate parent Task cancellation to the active favicon fetch task
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Cancels the current favicon fetching task if one is active.
    func cancel() {
        let task = self.takeCurrentTask()
        task?.cancel()
    }

}

private extension FaviconFinder {

    func replaceCurrentTask(
        _ task: Task<[FaviconURL], Error>,
        token: UUID
    ) -> Task<[FaviconURL], Error>? {
        self.taskLock.lock()
        defer { self.taskLock.unlock() }
        let previous = self.currentTask
        self.currentTask = task
        self.currentTaskToken = token
        return previous
    }

    func clearCurrentTask(ifMatching token: UUID) {
        self.taskLock.lock()
        defer { self.taskLock.unlock() }
        if self.currentTaskToken == token {
            self.currentTask = nil
            self.currentTaskToken = nil
        }
    }

    func takeCurrentTask() -> Task<[FaviconURL], Error>? {
        self.taskLock.lock()
        defer { self.taskLock.unlock() }
        let task = self.currentTask
        self.currentTask = nil
        self.currentTaskToken = nil
        return task
    }

}

// MARK: - NSError

private extension NSError {

    /// Checks if the error represents a cancellation.
    var isCancelled: Bool {
        self.code == NSURLErrorCancelled
    }

}
