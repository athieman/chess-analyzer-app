import Foundation

/// Process-wide pool of Stockfish engine handles.
///
/// Why this exists: Stockfish 19 shares its NNUE network between engines
/// through a `/tmp/stockfish-<uid>` shared-memory segment. The iOS sandbox
/// denies that path, so on a physical device every engine falls back to a
/// private copy of the network — roughly 109 MB per `sf_create`. The
/// simulator allows the path, so engine churn is invisible there; on the
/// device, constructing and dropping engines at SwiftUI re-render cadence
/// grew the process past the ~3.4 GB jetsam limit and killed it mid deep
/// scout. Pooling bounds how many engines exist at once.
///
/// An engine carries no persistent state between uses (`setFen` overwrites
/// the board), so short borrows can safely share pooled instances. A pooled
/// engine does keep the last `setThreads`/`setHash` settings applied to it;
/// that only affects search speed, not correctness.
final class EnginePool: @unchecked Sendable {

    static let shared = EnginePool()

    /// Most idle engines to keep warm. Each idle engine holds a ~109 MB
    /// network replica on iOS, so this number is deliberately small.
    static let maxIdle = 2

    private var idle: [ChessEngine] = []
    private let lock = NSLock()

    private init() {}

    /// Borrow an engine, creating one when the pool is empty.
    /// Call `release(_:)` when done with it.
    func acquire() -> ChessEngine {
        lock.lock()
        defer { lock.unlock() }
        if let engine = idle.popLast() { return engine }
        return ChessEngine()
    }

    /// Return a borrowed engine. Engines beyond `maxIdle` are dropped
    /// outright — their deinit frees the network replica.
    func release(_ engine: ChessEngine) {
        lock.lock()
        defer { lock.unlock() }
        guard idle.count < Self.maxIdle else { return }
        idle.append(engine)
    }

    /// Number of engines currently sitting idle (diagnostics only).
    var idleCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return idle.count
    }

    /// Drop every idle engine. Used on system memory warnings, where
    /// holding warm replicas is the wrong trade.
    func purgeIdle() {
        lock.lock()
        defer { lock.unlock() }
        idle.removeAll()
    }
}

/// Lazily-created engine for views that "own" one for their lifetime.
///
/// A plain `let engine = ChessEngine()` stored property in a SwiftUI view
/// struct runs on EVERY struct initialization — which happens on every
/// parent re-render — and on iOS each creation copies a ~109 MB network
/// replica. This holder defers creation until first actual use and returns
/// the engine to the pool on deinit. Call sites use `engine.borrowing()`;
/// repeated calls hand back the same instance, so setFen/use sequences
/// stay on one engine.
final class LazyChessEngine: @unchecked Sendable {

    private var engine: ChessEngine?
    private let lock = NSLock()

    /// The underlying engine, creating it on first use.
    func borrowing() -> ChessEngine {
        lock.lock()
        defer { lock.unlock() }
        if let engine { return engine }
        let engine = EnginePool.shared.acquire()
        self.engine = engine
        return engine
    }

    deinit {
        lock.lock()
        let engine = self.engine
        lock.unlock()
        if let engine { EnginePool.shared.release(engine) }
    }
}