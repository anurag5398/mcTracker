import Foundation

/// Pure generic depth-first traversal helpers, factored out of the
/// `AccessibilityExtractor` so the depth-limiting logic can be unit-tested
/// without any AX dependency.
enum AXTraversal {
    /// Iterative depth-limited DFS. Returns the first non-nil value produced
    /// by `value(_:)` for any node in the tree rooted at `root` whose depth
    /// from the root is `<= maxDepth`. The root itself is depth 0.
    ///
    /// - Parameters:
    ///   - root: Starting node.
    ///   - maxDepth: Maximum depth to descend. 0 means inspect only the root.
    ///   - children: Returns the direct children of a node.
    ///   - value: Returns the value to extract from a node, or nil if absent.
    static func findFirst<Node, Value>(
        root: Node,
        maxDepth: Int,
        children: (Node) -> [Node],
        value: (Node) -> Value?
    ) -> Value? {
        guard maxDepth >= 0 else { return nil }
        var stack: [(Node, Int)] = [(root, 0)]
        while let (node, depth) = stack.popLast() {
            if let v = value(node) { return v }
            guard depth < maxDepth else { continue }
            // Push children reversed so the first child is visited first
            // (standard DFS ordering on a stack).
            let kids = children(node)
            for k in kids.reversed() {
                stack.append((k, depth + 1))
            }
        }
        return nil
    }
}
