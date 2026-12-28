# Tigr Recursive Classes V1

**Proposed ownership model for recursive classes**

The proposed implementation targets the Rust evaluator and Cranelift native backend.

It defines recursive class types with finite layout, nullable uniquely owned fields, and safe post-construction mutation.

The numbered sections describe a proposed uniquely owned, acyclic model, including
the proposed `take()` and consuming `unwrap()` operations. For application code
using DaoMai today, see [using the current counted runtime](#using-the-current-counted-runtime).

## Using the current counted runtime

In the shipped native runtime, counted fields and container entries hold ownership.
An intact owning cycle keeps its objects alive after all outside references are gone.
Exit cleanup releases module bindings and leaves the cycle's own references in place.
[Compiler memory management](../../compiler/MEMORY.md#owning-reference-cycles)
describes the behavior and the leakmatrix cases.

Use an application-managed integer ID for a child's parent backlink. The parent
owns the child through its list. The child's `parent_id` holds a scalar and adds
no reference to the parent. If you resolve IDs through a table, account for parents
that have already been removed.

```python
class Child:
    def __init__(self, parent_id: int) -> None:
        self.parent_id = parent_id

class Parent:
    def __init__(self, parent_id: int) -> None:
        self.id = parent_id
        self.children: list[Child] = []

def main() -> None:
    parent = Parent(1)
    parent.children.append(Child(parent.id))
    print(parent.children[0].parent_id)

main()
```

To break an existing owning cycle, detach a link while you still hold a live
handle. In this two-node cycle, `a.peer` is a writable nullable field, so assigning
`None` releases its reference to `b`.

```python
class Node:
    peer: Node | None

    def __init__(self) -> None:
        self.peer = None

def link_then_detach() -> None:
    a = Node()
    b = Node()
    a.peer = b
    b.peer = a
    a.peer = None

link_then_detach()
```

For a graph with several cycles, remove enough owning edges to break every cycle
before giving up the last outside handle, including on error paths.

## Table of contents

1. [Architectural decisions](#1-architectural-decisions)
2. [Nullable types](#2-nullable-types)
3. [Ownership and extraction](#3-ownership-and-extraction)
4. [Post-construction assignment](#4-post-construction-assignment)
5. [Cycles and constructor self](#5-cycles-and-constructor-self)
6. [Compiler front end](#6-compiler-front-end)
7. [Nullable access and borrowing](#7-nullable-access-and-borrowing)
8. [Soundness invariants](#8-soundness-invariants)
9. [Backend and destruction](#9-backend-and-destruction)
10. [Implementation order](#10-implementation-order)
11. [Required tests](#11-required-tests)
12. [Python compatibility trade-offs](#12-python-compatibility-trade-offs)
13. [Complete linked-list example](#13-complete-linked-list-example)
14. [Release criteria](#14-release-criteria)

## 1. Architectural decisions

Tigr should support recursive **types**, not unrestricted cyclic object graphs. Linked lists, trees and mutually recursive class declarations require finite indirection and a terminating construction path, but do not require shared ownership or garbage collection.

| Feature | V1 decision |
|---|---|
| Recursive and mutually recursive class types | Supported |
| Nullability | Explicit `Optional[T]` and `None` |
| Ownership | Unique, move-once |
| Object layout | Finite owning handles for recursive edges |
| Constructor initialization | Every field initialized in `__init__` |
| Post-construction writes | Declared optional fields only, under exclusive access |
| Replacement | Drop old payload automatically |
| Extraction | Explicit `take()` |
| Unwrapping | Consuming `unwrap()` for owned values |
| Owning cycles and constructor self-escape | Forbidden |
| Recursive lists | Deferred |
| Persistent borrows, shared ownership, GC | Not required for V1 |

Keep nullability, ownership, borrowing and object identity separate. `Optional[T]` changes presence, never ownership.

## 2. Nullable types

```python
class Node:
    def __init__(self, value: int):
        self.value: int = value
        self.left: Optional[Node] = None
        self.right: Optional[Node] = None

root = Node(10)
root.left = Node(5)
root.right = Node(20)
```

`None` becomes an allowed constructor literal. The existing restricted constructor grammar and prohibition on arbitrary expressions and branching remain in force. An optional field initialized with `None` requires an explicit payload type. Syntax examples are proposed Tigr syntax, not verified against the current compiler.

Internally, `Optional[T] = Empty | Present(T)`. No general union system is required.

| Operation | Rule |
|---|---|
| `None` to `Optional[T]` | Allowed |
| `T` to `Optional[T]` | Implicit wrapping, with move if owned |
| `Optional[T]` to `Optional[T]` | Allowed subject to ownership |
| `None` to non-nullable `T` | Rejected |
| `Optional[T]` to `T` | Rejected without unwrap or supported narrowing |
| Unrelated payload type | Rejected |
| `x is None`, `x is not None` | Boolean, non-consuming |

Reject nested optionals, general unions, `T | None`, and optional borrowed references initially. Reject unspecified payloads rather than inferring an arbitrary type from `None`.

```python
node: Optional[Node] = None  # OK
node = Node(10)              # OK
node = 42                    # ERROR
other: Node = None           # ERROR
```

For heap-allocated classes with non-null owning handles, encode `None` as a null pointer and `Present` as the owning pointer. An optional class handle can then occupy eight bytes on a conventional 64-bit target. For scalars without a suitable unused representation, use a tag plus payload. If classes are currently stored inline, introduce indirection before allowing recursive fields; a tag alone does not break an infinite layout. Evaluator and native backend may use different representations but must expose the same semantics.

## 3. Ownership and extraction

Ownership is inherited from the payload:

```text
is_copy(Optional[T]) = is_copy(T)
is_owned(Optional[T]) = is_owned(T)
```

Copyable scalars remain copyable; owned classes, lists and strings remain owned according to existing Tigr semantics. Wrapping never duplicates an owning handle.

```python
child = Node(20)
a: Optional[Node] = child
b: Optional[Node] = child  # ERROR: already moved
```

Track initialization/move state separately from nullable presence:

| State | Readable | Reassignable |
|---|---|---|
| Empty | Yes | Yes |
| Present | Yes, subject to ownership | Yes |
| Moved | No | Yes |
| Uninitialized | No | Yes |

```python
a: Optional[Node] = Node(10)
b = a
print(a is None)  # ERROR: moved, not empty
a = None          # reinitialization
```

### 3.1. Explicit extraction

`take(slot: Optional[T]) -> Optional[T]` is a compiler intrinsic accepting a mutable place, not an ordinary by-value argument. It transfers the old value and replaces the slot with `None` as one logical operation under exclusive access. Empty input returns `None`.

```python
root = Node(10)
root.left = Node(20)
child = take(root.left)
assert root.left is None
assert take(root.left) is None
```

Reject `child = root.left` for owned fields: implicit extraction would create partially moved class instances. Ordinary fields must never become uninitialized after construction. A taken optional field is empty and remains valid.

### 3.2. Consuming unwrap

`unwrap(value: Optional[T]) -> T` consumes an owned optional local or temporary and returns its payload. An empty input raises `UnwrapError` (or an equivalent established Tigr exception). Cleanup must be correct on both success and failure.

```python
child = take(root.left)
if child is not None:
    node = unwrap(child)
    print(node.value)
```

Reject `unwrap(root.left)` for owned fields; allow `unwrap(take(root.left))`. A presence check does not transfer ownership.

## 4. Post-construction assignment

Allow assignment only to declared optional fields in V1. Existing rules for non-nullable fields remain unchanged. Dynamic attributes remain forbidden.

```python
root = Node(10)
root.left = Node(20)
root.left = Node(30)
root.left = None
root.unknown = Node(40)  # ERROR
```

A write requires an initialized, unmoved, mutable receiver; an existing eligible field; an assignable RHS; legal transfer of owned RHS values; no conflicting alias or borrow; and no invalidation of the destination or ownership cycle.

### 4.1. Duplicate ownership

```python
a = Node(1)
b = Node(2)
child = Node(3)
a.left = child
b.left = child  # ERROR: already moved
```

An explicit `clone()` may be used if the class supports independent cloning. It must not merely duplicate the owning pointer.

### 4.2. Replacement and cleanup

Reassignment is allowed; no explicit `del` is needed. Evaluate the RHS into an owned temporary, obtain exclusive access to the destination, replace the slot, and destroy the old payload exactly once. If destination evaluation fails, destroy the RHS temporary. If RHS evaluation fails, the replacement has not occurred (other RHS side effects are not rolled back). In V1 require the receiver to be a stable local place, or an explicitly supported exclusive receiver, not an arbitrary effectful expression.

```text
new_value = evaluate_rhs()
destination = acquire_exclusive_destination()
old_value = replace_slot(destination, new_value)
drop(old_value)
```

Generated destruction should be non-throwing and non-reentrant. Defer arbitrary user destructors until their semantics are defined.

| Operation | Previous payload | Final slot |
|---|---|---|
| `root.left = None` | Destroyed | Empty |
| `take(root.left)` | Transferred | Empty |
| `root.left = Node(30)` | Destroyed | New payload |
| `root.left = child` | Destroyed | Ownership of child |

## 5. Cycles and constructor self

The proposed V1 rejects owning self-references and ancestor insertion:

```python
node.left = node                 # ERROR
root.left.left = root            # ERROR

a.left = b
b.left = a                       # ERROR: b moved
```

Represent storage places as `RootVariable + FieldPath`. For V1, reject RHS ownership consumption or extraction from the destination's ownership root, including moves hidden inside function arguments. Use temporaries instead:

```python
root.left = take(root.right)     # ERROR in V1
root.left = take(root.left)      # ERROR in V1

temp = take(root.right)
root.left = temp                # OK
```

The root rule is sound only if distinct roots are proven disjoint owned trees and no unrestricted aliases exist. Do not infer disjointness merely from different variable names when borrowed receivers, globals, containers, callbacks or aliases can reach the same object. The smallest safe V1 permits only unique local owners, no escaping borrows and no RHS calls that can invalidate the receiver. Reject uncertain cases. Reserve/check the receiver throughout relevant RHS evaluation; account for indirect effects conservatively.

### 5.1. Constructor self-escape

Keep the existing prohibition:

```python
class Node:
    def __init__(self, value: int):
        self.value = value
        self.next = self         # ERROR
        self.child = Child(self) # ERROR
```

This includes aliases and derived values of the partially constructed instance. Allowing escape risks reads of uninitialized fields, ownership transfer before construction completes, dangling references on failure and ownership cycles. Nullable initialization makes it unnecessary.

Under this proposal, `self` in ordinary methods is non-owning and mutation requires exclusive receiver access. Moving or storing `self` as an owning value is forbidden. An application-managed scalar ID can represent a parent backlink. Shared object references need a separate ownership model.

## 6. Compiler front end

### 6.1. Nominal class identities

Never recursively expand class definitions when resolving or comparing their types.

```text
Type = Int | Float | Bool | String | Class(ClassId)
     | List(TypeId) | Optional(TypeId)

ClassId(42) = Node
Node.fields = [value: Int, left: Optional(Class(42))]
```

Class type equality is nominal ID equality. Intern type nodes if appropriate; keep class definitions in a separate symbol table.

### 6.2. Two-pass resolution

Pass 1: collect all class names and assign stable IDs before resolving field types. Pass 2: resolve field types and signatures against those IDs; validate layouts and mandatory ownership edges before checking executable bodies. These may be subphases within the existing second pass.

```python
class Parent:
    def __init__(self):
        self.child: Optional[Child] = None

class Child:
    def __init__(self):
        self.parent: Optional[Parent] = None
```

Both declarations are valid. This does not authorize creating an owning cycle between instances.

### 6.3. Layout versus constructibility

Layout validation follows inline storage edges only. Indirection breaks layout recursion. Independently, reject cycles of mandatory uniquely owned class fields because the current constructor model offers no finite base case. Build a graph of mandatory edges, excluding nullable edges, then use DFS or strongly connected components to detect cycles.

| Declaration | V1 |
|---|---|
| `Node.next: Node` | Rejected |
| `Node.next: Optional[Node]` | Allowed |
| `A -> B -> C -> A`, all mandatory | Rejected |
| `A -> B -> Optional[C] -> A` | Allowed, assuming finite representation |
| `Node.children: list[Node]` | Deferred |
| `Node.children: Optional[list[Node]]` | Deferred |

The nullable break permits finite construction; it does not guarantee that every user-written constructor call terminates. Maintain existing restrictions on recursive containers.

### 6.4. Minimal component changes

| Component | Change |
|---|---|
| Lexer/parser/AST | Reuse existing literal, annotation, generic type and assignment forms if available; otherwise extend only required forms |
| Symbol table | Predeclare stable class IDs |
| Type resolver | Nominal references, no structural expansion |
| Layout | Finite representation and cycle validation |
| Type checker | Optional assignability, constructor rules, eligible field writes |
| Ownership checker | Payload ownership, move states, exclusive places, overlap checks |
| Flow analysis | Conditional moves, cleanup and presence checks |
| Evaluator | Same transfer, replacement, extraction and cleanup semantics |
| Cranelift lowering | Representation, checks, slot operations and drops |
| Diagnostics | Explicit recursive-type, move, alias and nullable-access errors |

## 7. Nullable access and borrowing

### Option A — minimal V1

Require explicit extraction and unwrap when accessing an owned optional payload:

```python
child = take(root.left)
if child is not None:
    node = unwrap(child)
    print(node.value)
    root.left = node
```

This temporarily detaches the payload; it is not observationally equivalent to a borrow when intervening code fails. No persistent borrow or field refinement is necessary. Presence testing itself is allowed.

### Option B — Python-like access (follow-up)

```python
if root.left is not None:
    print(root.left.value)
```

Requires a valid non-null proof and a non-escaping borrow. Initially restrict borrows to one expression. A borrow cannot be stored as an owner, escape, outlive its source, or coexist with conflicting moves, replacement or destruction. Invalidate presence refinements after potentially mutating calls and across `await` unless proven stable. A checked access at the point of use can avoid maintaining long-lived refinements. Nested traversal and exclusive mutable receivers should be added only once their place and alias rules are implemented.

Ship A before B. If bootstrap usability requires read-only tree traversal, prioritize B immediately after the core ownership feature.

## 8. Soundness invariants

1. **Unique ownership:** each live owned object has exactly one owner, including compiler-managed temporaries.
2. **Valid field state:** each initialized optional field contains empty or a valid owned/copyable payload.
3. **No use after move:** moved storage cannot be read, dropped or moved again until initialized.
4. **Acyclic ownership:** no owned object owns itself directly or indirectly.
5. **Valid access:** non-owning access cannot outlive or conflict with the owning storage.

### Preservation argument

| Operation | Preservation |
|---|---|
| Construction | Fresh allocation; initialize all fields before publishing owner; clean up initialized fields on failure |
| Wrapping | Transfer owner, do not duplicate |
| Replacement | Move from a disjoint owner, publish valid slot, drop old owner once |
| `take` | Transfer owner, leave empty slot |
| `unwrap` | Consume optional, transfer payload or raise |
| Clear | Publish empty, destroy prior owner |
| Borrow | No new owner; prohibit conflicting access |
| Scope exit | Drop only live owned storage |

Attaching a disjoint owned tree to another owned tree cannot create a cycle. Exclusive access and disjointness checks are necessary premises of this proof. Extraction disconnects an edge before transferring the subtree. These operations preserve the forest of uniquely owned objects by induction, provided the initial heap satisfies the invariants.

Conditional moves require conservative joins and path-correct cleanup:

```python
child = Node(20)
if condition:
    root.left = child
print(child.value)  # ERROR: possibly moved
```

```text
Available + Available = Available
Moved + Moved = Moved
Available + Moved = MaybeMoved
Empty + Present = UnknownPresence
```

Reject reads of `MaybeMoved`; use drop flags or equivalent path-sensitive cleanup. Compute loop states to a fixed point and handle exceptional edges. Move state and presence are separate. Constructor failure must clean only initialized fields. Pending RHS temporaries must be cleaned up on failure. No implicit copy of an owning pointer is allowed in either backend.

This is a conditional soundness argument for the proposed subset, not a proof of the current implementation. Existing aliasing, allocation, FFI, thread transfer and exception machinery must satisfy the same invariants. If unrestricted aliases exist today, restrict them before enabling this feature.

## 9. Backend and destruction

Conceptual IR operations (not necessarily new physical instructions):

```text
OPTION_NONE
OPTION_WRAP
OPTION_IS_NONE
OPTION_UNWRAP_MOVE
SLOT_REPLACE
SLOT_TAKE
DROP
```

Nullable class handles typically lower to a zero store, pointer comparison, conditional drop, and ordinary load/store transfer. For `take`:

```text
old = load(slot)
store(slot, null)
result = old
```

This must run under exclusive access; no hardware atomic is needed for non-shared objects. Native lowering and evaluator must agree on ownership, error paths and destruction. Rust-managed evaluator references must not silently mask invalid Tigr moves.

Thread/task transfer is allowed only when the complete owned type satisfies Tigr's thread-transfer requirements. V1 does not authorize shared mutable access. No borrow may survive suspension without an appropriate lifetime/exclusivity proof.

### 9.1. Stack-safe destruction

Naive recursive drop can overflow the stack for deep lists or ASTs. A production implementation should use an iterative destruction worklist, transferring each pending object to the worklist, extracting children, destroying remaining resources and freeing the object. The worklist owns pending children; no visited set is required for a proven ownership forest. Ensure its storage/failure handling cannot leak or double-drop. Specialized iterative list destruction or bounded-depth handling may be simpler for the bootstrap stage. Document any initial depth limitation; do not claim arbitrary-depth safety until verified.

## 10. Implementation order

| Stage | Deliverable | Dependency / release gate |
|---|---|---|
| 1 | Nominal IDs, two-pass type resolution, layout and mandatory-cycle checks | Independently shippable; keep recursive fields disabled |
| 2 | Copyable optional locals, None and presence checks | Both backends agree |
| 3 | Owned optional locals, move/drop flags, consuming unwrap | Correct normal and exceptional cleanup |
| 4 | Nullable recursive fields and generated destructors | Finite layout and conditional drop |
| 5 | Exclusive field mutation, replacement, take and root-overlap checks | Complete minimum useful V1; no unsafe alias paths |
| 6 | Temporary borrows, refinement, nested traversal | Separate usability improvement |
| 7 | Recursive containers, arena IDs, weak/shared references | Separate ownership design |

Do not expose incomplete owned-field operations between stages. Feature-gate until prerequisites are satisfied. Keep evaluator and native semantics synchronized at every release.

## 11. Required tests

Run all applicable tests against both the evaluator and native backend. Test compile-fail diagnostics as well as successful runtime behavior.

| Test | Expected |
|---|---|
| Optional scalar empty/present | Pass |
| None to non-nullable | Compile error |
| Recursive nullable class | Pass |
| Mutual recursive declarations with nullable break | Pass |
| Mandatory recursive cycle | Compile error |
| Fresh child assignment | Pass |
| Duplicate owned assignment | Compile error |
| Replace occupied field | Old payload dropped once |
| Clear occupied field | Old payload dropped once |
| Take occupied field | Transfer, source empty |
| Take empty field / repeated take | None |
| Move optional twice / read moved optional | Compile error |
| Reinitialize moved optional | Pass |
| Implicit owned field move | Compile error |
| Unwrap empty | Runtime exception |
| Direct or indirect owning self-cycle | Compile error |
| Constructor self-escape, including derived values | Compile error |
| Conditional move then unconditional read | Compile error |
| Loop back-edge move state | Correct fixed-point validation |
| RHS evaluation fails | Replacement not performed |
| Destination evaluation fails after RHS | RHS temporary cleaned |
| Constructor fails after partial initialization | Initialized fields cleaned once |
| Conflicting mutation during borrow | Compile error |
| Aliased destination disguised by distinct names | Rejected unless proven safe |
| RHS call that indirectly consumes receiver | Compile error |
| Large list/tree drop | No leak; production stack safety |
| Repeated replacement and extraction | Stable live-allocation count |
| Cross-thread shared mutation without synchronization | Rejected |

Instrument allocations with unique IDs and verify:

```text
double_free_count = 0
use_after_free_count = 0
unaccounted_live_allocations = 0
```

Use allocator instrumentation and memory-checking tools where available; counters alone do not prove absence of invalid memory access. Generate randomized legal operation sequences and compare evaluator/native results. Test exceptions, early returns, branches and loops. Test deep destruction separately.

## 12. Python compatibility trade-offs

| Python-style expectation | Minimal V1 | Future option |
|---|---|---|
| `x = node.left` | Reject owned extraction | Explicit non-owning access |
| `if node.left is not None` then nested read | Presence check only | Temporary borrow and narrowing |
| `node.left = node` | Reject | Explicit shared/weak reference or arena ID |
| Same object in several fields | Reject duplicate ownership | Shared ownership |
| Parent pointer | Reject owning cycle | Weak reference or arena handle |
| Move between sibling fields | Explicit take + temporary | Field-sensitive analysis |
| `Node | None` | `Optional[Node]` | Syntax sugar |
| `list[Node]` | Deferred | Recursive container semantics |
| Dynamic attributes | Reject | Separate dynamic model |
| `del node.left` | Assign None | Optional syntax sugar |
| Constructor publishes self | Reject | Separate initialization/escape analysis |

Tigr can preserve Python-like syntax while deliberately using different object identity and ownership semantics. Unrestricted Python reference assignment cannot be combined with implicit unique ownership without a distinct alias model.

## 13. Complete linked-list example

```python
class Node:
    def __init__(self, value: int):
        self.value: int = value
        self.next: Optional[Node] = None


def push_front(head: Optional[Node], value: int) -> Node:
    node = Node(value)
    node.next = head
    return node


head: Optional[Node] = None
head = push_front(head, 30)
head = push_front(head, 20)
head = push_front(head, 10)

while head is not None:
    node = unwrap(head)
    print(node.value)
    head = take(node.next)
```

Expected output:

```text
10
20
30
```

This destructively traverses the list in linear time with constant traversal stack. Each iteration consumes the old head and detaches the remaining list. The example assumes assignment can consume its previous local value on the RHS and reinitialize the same local on success. If the existing checker does not support this, use a separate temporary or add explicit local reinitialization semantics. The examples in the numbered sections specify the proposed model.

## 14. Release criteria

- [ ] Nominal class resolution no longer expands recursive definitions.
- [ ] All allowed recursive layouts are finite.
- [ ] Mandatory ownership cycles are rejected.
- [ ] Nullable presence is independent of move state.
- [ ] Owned fields cannot be implicitly copied or partially moved.
- [ ] Replacement, extraction and exception cleanup preserve unique ownership.
- [ ] Destination exclusivity and disjointness are established, not assumed from names.
- [ ] Constructor self-escape remains forbidden.
- [ ] Evaluator and Cranelift pass equivalent positive and negative tests.
- [ ] Deep destruction limitations are documented or eliminated.
- [ ] Recursive containers and shared/cyclic references remain gated.

**Final recommendation:** adopt explicit nullable uniquely owned class handles, `take()`, consuming `unwrap()`, exclusive slot replacement, nominal type resolution and a conservative acyclic ownership model before adding advanced OOP. This is sufficient for many bootstrap compiler structures without reference counting, GC or a general-purpose borrow checker.

**Verification status:** the uniquely owned V1 model is a design proposal. Its representation, intrinsics and diagnostics require validation against the compiler before implementation.
