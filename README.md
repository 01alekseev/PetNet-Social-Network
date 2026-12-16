# PetNet

**Decentralized Social Network Protocol on Ethereum**

PetNet is a decentralized social networking protocol built on Ethereum, inspired by the simplicity and open publishing model of early Twitter.

Its architecture is designed around direct interaction with on-chain smart contracts, without relying on a centralized social-network server or a single platform operator to manage identities, publications, and social relationships.

In this sense, PetNet represents a particularly direct and uncompromising approach to decentralized microblogging: the protocol lives on the blockchain, while anyone can independently build, host, and operate their own interface or infrastructure.

There is no mandatory official frontend, centralized account system, or platform administrator controlling participation at the protocol level.

PetNet stores domain profiles, posts, comments, replies, reposts, follow relationships, and per-domain activity feeds directly through its smart contracts. Domain identity and ownership are provided by PDN Core.

**No central platform, mandatory interface, and single operator controlling the network.**

PetNet is a protocol that anyone can build upon.

---

## Ethereum Mainnet

| Parameter | Value |
|---|---|
| Network | Ethereum Mainnet |
| PetNet | `0x86F410Af06819D3829f96f722cC1e2e16C52E051` |
| PDN Core | `0x238B9b6De2A247178307d504e9B8DE5A98be4864` |

[PetNet contract](https://etherscan.io/address/0x86F410Af06819D3829f96f722cC1e2e16C52E051)

## First Publication

PetNet's first on-chain post and comment were successfully published on Ethereum Mainnet.

**Post**
- Author: `Petoron`
- Content: `PetNet!`
- Post ID: `1`
- Transaction: [View on Etherscan](https://etherscan.io/tx/0x2593916ad63e3cae840ae0e5bf50dd0f02e24f5dade8c759027b623437c318eb)
- Status: Confirmed

**First Comment**
- Author: `Ivan Alekseev`
- Content: `Hi, PetNet!`
- Transaction: [View on Etherscan](https://etherscan.io/tx/0x4db6bf052fcc0a4a491f253fe363d7cfc21c5107a55fdd52733f9060f83e8c5f)
- Status: Confirmed

This marks the first post and the first comment recorded by PetNet on Ethereum Mainnet.

## Identity and Access

Every social object is associated with a PDN `domainId`.

PetNet uses the following PDN Core functions:

- `ownerOf(domainId)` — verifies domain existence and ownership.
- `canonicalNameOf(domainId)` — determines the name-based tier.
- `isVerified(domainId)` — checks Verified status.

A write operation for a domain requires `ownerOf(domainId) == msg.sender`.

The PDN Core address is supplied to the constructor and stored as an immutable value. The constructor rejects a zero address or an address without deployed code.

## Domain Tiers and Limits

Tier priority:

1. Verified — `isVerified(domainId)` is true.
2. Paid — canonical name is 11 bytes or fewer.
3. Free — canonical name is more than 11 bytes.

| Tier | Maximum post length | Posts per UTC day | Comments per UTC day |
|---|---:|---:|---:|
| Free | 120 characters | 3 | 3 |
| Paid | 280 characters | 14 | 14 |
| Verified | 500 characters | 21 | 21 |

Post and comment quotas are tracked separately. Quotas reset at the UTC day boundary.

The non-verified tier is cached on the first state-changing tier lookup. Verified status is checked directly and takes priority over the cached tier.

Text must be non-empty, valid UTF-8, and within the applicable character limit. Length validation counts Unicode code points.

## Profiles

### `updateProfile(uint256 domainId, string bio, string link)`

Updates a domain profile. Only the domain owner can call it.

- `bio`: maximum 120 characters.
- `link`: maximum 70 characters.
- Empty values are allowed.

### `getProfile(uint256 domainId)`

Returns:

- `followersCount`
- `followingCount`
- `bio`
- `link`

## Posts

### `createPost(uint256 domainId, string content) returns (uint64 postId)`

Creates a post for a domain. Checks domain ownership, tier-based text length, and the daily post quota. New posts use `COMMENT_EVERYONE` by default.

### `editPost(uint256 postDomainId, uint64 postId, string content)`

Edits a post. Only its author domain owner can edit it, and only within 24 hours of creation. The current tier determines the maximum post length.

### `getPost(uint256 postDomainId, uint64 postId)`

Returns:

- `authorDomainId`
- `content`
- `createdAt`
- `editedAt`
- `commentMode`

### `setCommentMode(uint256 postDomainId, uint64 postId, uint8 mode)`

Changes who can comment. Only the post's author domain owner can call it.

| Constant | Value | Access |
|---|---:|---|
| `COMMENT_EVERYONE` | 0 | All tiers |
| `COMMENT_PAID_OR_VERIFIED` | 1 | Paid and Verified tiers |

## Comments and Replies

### `createComment(uint256 domainId, uint256 postDomainId, uint64 postId, uint256 parentCommentDomainId, uint64 parentCommentId, string content) returns (uint64 commentId)`

Creates a comment or reply.

- The caller must own `domainId`.
- The target post must exist.
- Maximum content length: 280 characters.
- The domain's daily comment quota applies.
- The post's comment mode is enforced.
- A reply must reference an existing comment belonging to the same post.

For a top-level comment, both parent fields must be zero:

- `parentCommentDomainId = 0`
- `parentCommentId = 0`

### `editComment(uint256 commentDomainId, uint64 commentId, string content)`

Edits a comment. Only its author domain owner can edit it, and only within 24 hours of creation. Maximum content length is 280 characters.

### `getComment(uint256 commentDomainId, uint64 commentId)`

Returns:

- `authorDomainId`
- `postDomainId`
- `postId`
- `parentCommentDomainId`
- `parentCommentId`
- `content`
- `createdAt`
- `editedAt`

### `getPostComments(uint256 postDomainId, uint64 postId, uint64 cursor, uint8 limit)`

Returns a paginated list of top-level comments. Newest entries are returned first.

### `getCommentReplies(uint256 commentDomainId, uint64 commentId, uint64 cursor, uint8 limit)`

Returns a paginated list of replies. Newest entries are returned first.

Both functions return `page`, `nextCursor`, and `hasMore`.

## Reposts

### `repost(uint256 domainId, uint256 targetDomainId, uint64 targetPostId) returns (uint64 repostId)`

Creates a repost of an existing post. The caller must own `domainId`. The same domain cannot have the same post actively reposted more than once.

### `removeRepost(uint256 domainId, uint64 repostId)`

Deactivates a repost. The repost record remains stored; its `active` field becomes `false`.

### `getRepost(uint256 domainId, uint64 repostId)`

Returns:

- `targetDomainId`
- `targetPostId`
- `createdAt`
- `active`

### `isReposted(uint256 domainId, uint256 targetDomainId, uint64 targetPostId)`

Returns whether the domain currently has an active repost of the specified post.

## Following

### `follow(uint256 domainId, uint256 targetDomainId)`

Creates a follow relationship. The caller must own `domainId`.

- Self-following is rejected.
- Duplicate follows are rejected.
- Both profile counters are updated.

### `unfollow(uint256 domainId, uint256 targetDomainId)`

Removes an existing follow relationship and updates both profile counters.

### `isFollowing(uint256 domainId, uint256 targetDomainId)`

Returns whether the follow relationship exists.

### `getFollowing(uint256 domainId, uint64 cursor, uint8 limit)`

Returns a paginated list of followed domain IDs, newest follows first. Removal uses swap-and-pop, so list order can change after an unfollow.

Returns `page`, `nextCursor`, and `hasMore`.

## Activity Feed

Each domain has its own activity feed.

| Constant | Value | Activity |
|---|---:|---|
| `ACTIVITY_POST` | 0 | Post created |
| `ACTIVITY_COMMENT` | 1 | Top-level comment created |
| `ACTIVITY_REPLY` | 2 | Reply created |
| `ACTIVITY_REPOST` | 3 | Repost created |
| `ACTIVITY_UNREPOST` | 4 | Repost removed |

### `getFeed(uint256 domainId, uint64 cursor, uint8 limit)`

Returns a paginated activity feed, newest first.

Each `ActivityView` contains:

- `activityId`
- `objectDomainId`
- `objectId`
- `timestamp`
- `eventType`

Returns `page`, `nextCursor`, and `hasMore`.

### `getFeedLength(uint256 domainId)`

Returns the number of activity entries for the domain.

## Usage and ID Queries

### `getDailyUsage(uint256 domainId)`

Returns:

- `used` — posts used today.
- `maximum` — daily post limit.
- `maxCharacters` — maximum post length for the current tier.
- `resetsAt` — next UTC quota reset timestamp.
- `commentUsed` — comments used today.
- `commentMaximum` — daily comment limit.

### Next ID functions

- `nextPostId(domainId)`
- `nextCommentId(domainId)`
- `nextRepostId(domainId)`

Each returns the next ID for that object type and domain. IDs start at `1`.

## Pagination

The comment, reply, following, and activity-feed queries use:

- `cursor` — pagination position.
- `limit` — number of returned entries.
- `LATEST_CURSOR` — `type(uint64).max`, used to start from the newest entries.

The allowed page size is 1–50. Results are returned newest first. Each paginated function returns `page`, `nextCursor`, and `hasMore`.

## Events

- `ProfileUpdated`
- `PostCreated`
- `CommentCreated`
- `PostEdited`
- `CommentEdited`
- `CommentModeChanged`
- `RepostCreated`
- `RepostRemoved`
- `ActivityAdded`
- `Followed`
- `Unfollowed`

Events expose state changes for clients and off-chain indexers.

## Custom Errors

- `InvalidPDNCore`
- `NotDomainOwner`
- `InvalidText`
- `TextTooLong`
- `InvalidPost`
- `InvalidComment`
- `InvalidCommentMode`
- `CommentsRestricted`
- `AlreadyFollowing`
- `NotFollowing`
- `SelfFollow`
- `AlreadyReposted`
- `NotReposted`
- `PageTooLarge`
- `DailyLimitReached`
- `TimestampOverflow`
- `EditWindowExpired`

---

## Getting Started

To use PetNet, you need a **Petoron Domain Name (PDN)**, which serves as your on-chain identity within the Petoron ecosystem.

If you don't have a PDN domain yet, you can obtain one through the official Petoron Domain Name project.

**PDN Repository:**  
https://github.com/01alekseev/Petoron-Domain-Name

The repository contains the instructions, documentation, and tools required to obtain and manage your PDN domain.

Once you have a PDN domain, a compatible wallet, and access to an Ethereum RPC endpoint, you can connect to PetNet using any compatible client or interface.

---

## Interface Availability

PetNet is currently available as an on-chain protocol. An official local user interface has not yet been released.

Until an official interface becomes available, developers and users can create and run their own local interfaces using HTML, JavaScript, the PetNet smart contract interface (ABI), Ethereum RPC, or independently developed SDKs.

Anyone can build a compatible frontend, desktop application, or other client to interact directly with the deployed PetNet smart contracts. No permission from Petoron is required to develop an independent interface.

An official local PetNet interface may be released in the future. Its development and release timeline have not yet been announced.

**PetNet is a protocol, not a finished centralized application. You are free to build your own way to use it.**

---

Petoron | Ivan Alekseev
