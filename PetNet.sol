// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.24;

/*
Copyright (c) Ivan Alekseev

Licensed under the PetoronAI Community License (PCL)
or a valid PetoronAI Commercial License.
*/

interface IPetoronDomainCore {
    function ownerOf(uint256 tokenId) external view returns (address);
    function canonicalNameOf(uint256 tokenId) external view returns (string memory);
    function isVerified(uint256 tokenId) external view returns (bool);
}

contract PetNet {
    address public immutable pdnCore;

    uint8 public constant COMMENT_EVERYONE = 0;
    uint8 public constant COMMENT_PAID_OR_VERIFIED = 1;

    uint8 public constant ACTIVITY_POST = 0;
    uint8 public constant ACTIVITY_COMMENT = 1;
    uint8 public constant ACTIVITY_REPLY = 2;
    uint8 public constant ACTIVITY_REPOST = 3;
    uint8 public constant ACTIVITY_UNREPOST = 4;

    uint8 private constant TIER_FREE = 0;
    uint8 private constant TIER_PAID = 1;
    uint8 private constant TIER_VERIFIED = 2;

    uint8 private constant MAX_FEED_PAGE = 50;
    uint64 public constant LATEST_CURSOR = type(uint64).max;
    uint16 private constant MAX_BIO_CHARACTERS = 120;
    uint16 private constant MAX_LINK_CHARACTERS = 70;
    uint16 public constant MAX_COMMENT_CHARACTERS = 280;
    uint48 private constant POST_EDIT_WINDOW = 24 hours;

    struct ActivityView {
        uint64 activityId;
        uint256 objectDomainId;
        uint64 objectId;
        uint48 timestamp;
        uint8 eventType;
    }

    mapping(uint256 => uint64) private nextPostIds;
    mapping(uint256 => uint64) private nextCommentIds;
    mapping(uint256 => uint64) private nextRepostIds;

    struct Profile {
        uint64 followersCount;
        uint64 followingCount;
        string bio;
        string link;
    }

    struct Post {
        uint256 authorDomainId;
        uint48 createdAt;
        uint48 editedAt;
        uint8 commentMode;
        string content;
    }

    struct Comment {
        uint256 authorDomainId;
        uint256 postDomainId;
        uint64 postId;
        uint256 parentCommentDomainId;
        uint64 parentCommentId;
        uint48 createdAt;
        uint48 editedAt;
        string content;
    }

    struct Activity {
        uint256 objectDomainId;
        uint64 objectId;
        uint48 timestamp;
        uint8 eventType;
    }

    struct ObjectRef {
        uint256 domainId;
        uint64 objectId;
    }

    struct Repost {
        uint256 targetDomainId;
        uint64 targetPostId;
        uint48 createdAt;
        bool active;
    }

    struct Quota {
        uint32 day;
        uint8 count;
    }

    mapping(uint256 => Profile) private profiles;
    mapping(uint256 => mapping(uint64 => Post)) private posts;
    mapping(uint256 => mapping(uint64 => Comment)) private comments;
    mapping(uint256 => mapping(uint64 => ObjectRef[])) private postComments;
    mapping(uint256 => mapping(uint64 => ObjectRef[])) private commentReplies;
    mapping(uint256 => mapping(uint64 => Repost)) private reposts;
    mapping(uint256 => mapping(uint256 => mapping(uint64 => bool))) private activeReposts;
    mapping(uint256 => Activity[]) private activityFeed;
    mapping(uint256 => mapping(uint256 => bool)) private following;
    mapping(uint256 => uint256[]) private followingLists;
    mapping(uint256 => mapping(uint256 => uint256)) private followingIndex;

    mapping(uint256 => Quota) private dailyQuota;
    mapping(uint256 => Quota) private dailyCommentQuota;
    mapping(uint256 => uint8) private cachedTier;

    event ProfileUpdated(uint256 indexed domainId);
    event PostCreated(uint256 indexed domainId, uint64 indexed postId, string content, uint48 timestamp);
    event CommentCreated(uint256 indexed authorDomainId, uint64 indexed commentId, uint256 indexed postDomainId, uint64 postId, uint256 parentCommentDomainId, uint64 parentCommentId, string content, uint48 timestamp);
    event PostEdited(uint256 indexed postDomainId, uint64 indexed postId, string content, uint48 timestamp);
    event CommentEdited(uint256 indexed commentDomainId, uint64 indexed commentId, string content, uint48 timestamp);
    event CommentModeChanged(uint256 indexed postDomainId, uint64 indexed postId, uint8 mode);
    event RepostCreated(uint256 indexed domainId, uint64 indexed repostId, uint256 targetDomainId, uint64 targetPostId);
    event RepostRemoved(uint256 indexed domainId, uint64 indexed repostId);
    event ActivityAdded(uint256 indexed domainId, uint64 indexed activityId, uint8 eventType, uint256 objectDomainId, uint64 objectId, uint48 timestamp);
    event Followed(uint256 indexed followerDomainId, uint256 indexed followedDomainId);
    event Unfollowed(uint256 indexed followerDomainId, uint256 indexed unfollowedDomainId);

    error InvalidPDNCore();
    error NotDomainOwner();
    error InvalidText();
    error TextTooLong();
    error InvalidPost();
    error InvalidComment();
    error InvalidCommentMode();
    error CommentsRestricted();
    error AlreadyFollowing();
    error NotFollowing();
    error SelfFollow();
    error AlreadyReposted();
    error NotReposted();
    error PageTooLarge();
    error DailyLimitReached();
    error TimestampOverflow();
    error EditWindowExpired();

    function _timestamp() internal view returns (uint48) {
        if (block.timestamp > type(uint48).max) revert TimestampOverflow();
        return uint48(block.timestamp);
    }

    constructor(address pdnCoreAddress) {
        if (pdnCoreAddress == address(0) || pdnCoreAddress.code.length == 0) revert InvalidPDNCore();
        pdnCore = pdnCoreAddress;
    }

    function updateProfile(uint256 domainId, string calldata bio, string calldata link) external {
        if (bytes(bio).length != 0) _validateText(bio, MAX_BIO_CHARACTERS);
        if (bytes(link).length != 0) _validateText(link, MAX_LINK_CHARACTERS);

        _requireOwner(domainId);
        Profile storage profile = profiles[domainId];
        profile.bio = bio;
        profile.link = link;

        emit ProfileUpdated(domainId);
    }

    function getProfile(uint256 domainId) external view returns (
        uint64 followersCount,
        uint64 followingCount,
        string memory bio,
        string memory link
    ) {
        _requireDomain(domainId);
        Profile storage profile = profiles[domainId];
        return (profile.followersCount, profile.followingCount, profile.bio, profile.link);
    }

    function createPost(uint256 domainId, string calldata content) external returns (uint64 postId) {
        _requireOwner(domainId);
        uint8 tier = _tierOf(domainId);
        _validateText(content, _maxPostLength(tier));
        _consumeQuota(dailyQuota[domainId], _maxDailyPosts(tier));

        postId = _nextId(nextPostIds[domainId]);
        nextPostIds[domainId] = postId + 1;
        uint48 timestamp = _timestamp();
        posts[domainId][postId] = Post({
            authorDomainId: domainId,
            createdAt: timestamp,
            editedAt: 0,
            commentMode: COMMENT_EVERYONE,
            content: content
        });

        emit PostCreated(domainId, postId, content, timestamp);
        _addActivity(domainId, ACTIVITY_POST, domainId, postId, timestamp);
    }

    function editPost(uint256 postDomainId, uint64 postId, string calldata content) external {
        Post storage post = posts[postDomainId][postId];
        if (post.createdAt == 0) revert InvalidPost();
        _requireOwner(post.authorDomainId);
        if (block.timestamp > uint256(post.createdAt) + POST_EDIT_WINDOW) revert EditWindowExpired();
        _validateText(content, _maxPostLength(_tierOf(post.authorDomainId)));

        post.content = content;
        post.editedAt = _timestamp();
        emit PostEdited(postDomainId, postId, content, post.editedAt);
    }

    function setCommentMode(uint256 postDomainId, uint64 postId, uint8 mode) external {
        Post storage post = posts[postDomainId][postId];
        if (post.createdAt == 0) revert InvalidPost();
        if (mode > COMMENT_PAID_OR_VERIFIED) revert InvalidCommentMode();
        _requireOwner(post.authorDomainId);

        post.commentMode = mode;
        emit CommentModeChanged(postDomainId, postId, mode);
    }

    function createComment(
        uint256 domainId,
        uint256 postDomainId,
        uint64 postId,
        uint256 parentCommentDomainId,
        uint64 parentCommentId,
        string calldata content
    ) external returns (uint64 commentId) {
        Post storage post = posts[postDomainId][postId];
        if (post.createdAt == 0) revert InvalidPost();

        _requireOwner(domainId);
        uint8 tier = _tierOf(domainId);
        if (post.commentMode == COMMENT_PAID_OR_VERIFIED && tier == TIER_FREE) {
            revert CommentsRestricted();
        }

        _validateText(content, MAX_COMMENT_CHARACTERS);
        _consumeQuota(dailyCommentQuota[domainId], _maxDailyPosts(tier));

        if (parentCommentId != 0) {
            Comment storage parent = comments[parentCommentDomainId][parentCommentId];
            if (
                parent.createdAt == 0 ||
                parent.postDomainId != postDomainId ||
                parent.postId != postId
            ) revert InvalidComment();
        } else if (parentCommentDomainId != 0) {
            revert InvalidComment();
        }

        commentId = _nextId(nextCommentIds[domainId]);
        nextCommentIds[domainId] = commentId + 1;
        uint48 timestamp = _timestamp();
        comments[domainId][commentId] = Comment({
            authorDomainId: domainId,
            postDomainId: postDomainId,
            postId: postId,
            parentCommentDomainId: parentCommentDomainId,
            parentCommentId: parentCommentId,
            createdAt: timestamp,
            editedAt: 0,
            content: content
        });

        uint8 eventType = parentCommentId == 0 ? ACTIVITY_COMMENT : ACTIVITY_REPLY;
        if (parentCommentId == 0) postComments[postDomainId][postId].push(ObjectRef(domainId, commentId));
        else commentReplies[parentCommentDomainId][parentCommentId].push(ObjectRef(domainId, commentId));
        emit CommentCreated(domainId, commentId, postDomainId, postId, parentCommentDomainId, parentCommentId, content, timestamp);
        _addActivity(domainId, eventType, domainId, commentId, timestamp);
    }

    function editComment(uint256 commentDomainId, uint64 commentId, string calldata content) external {
        Comment storage comment = comments[commentDomainId][commentId];
        if (comment.createdAt == 0) revert InvalidComment();
        _requireOwner(comment.authorDomainId);
        if (block.timestamp > uint256(comment.createdAt) + POST_EDIT_WINDOW) revert EditWindowExpired();
        _validateText(content, MAX_COMMENT_CHARACTERS);

        comment.content = content;
        comment.editedAt = _timestamp();
        emit CommentEdited(commentDomainId, commentId, content, comment.editedAt);
    }

    function repost(uint256 domainId, uint256 targetDomainId, uint64 targetPostId) external returns (uint64 repostId) {
        Post storage post = posts[targetDomainId][targetPostId];
        if (post.createdAt == 0) revert InvalidPost();

        _requireOwner(domainId);
        if (activeReposts[domainId][targetDomainId][targetPostId]) revert AlreadyReposted();
        repostId = _nextId(nextRepostIds[domainId]);
        nextRepostIds[domainId] = repostId + 1;
        activeReposts[domainId][targetDomainId][targetPostId] = true;
        uint48 timestamp = _timestamp();
        reposts[domainId][repostId] = Repost({
            targetDomainId: targetDomainId,
            targetPostId: targetPostId,
            createdAt: timestamp,
            active: true
        });
        _addActivity(domainId, ACTIVITY_REPOST, domainId, repostId, timestamp);
        emit RepostCreated(domainId, repostId, targetDomainId, targetPostId);
    }

    function removeRepost(uint256 domainId, uint64 repostId) external {
        _requireOwner(domainId);
        Repost storage item = reposts[domainId][repostId];
        if (!item.active) revert NotReposted();
        item.active = false;
        activeReposts[domainId][item.targetDomainId][item.targetPostId] = false;
        uint48 timestamp = _timestamp();
        _addActivity(domainId, ACTIVITY_UNREPOST, domainId, repostId, timestamp);
        emit RepostRemoved(domainId, repostId);
    }

    function getRepost(uint256 domainId, uint64 repostId) external view returns (
        uint256 targetDomainId,
        uint64 targetPostId,
        uint48 createdAt,
        bool active
    ) {
        _requireDomain(domainId);
        Repost storage item = reposts[domainId][repostId];
        if (item.createdAt == 0) revert InvalidPost();
        return (item.targetDomainId, item.targetPostId, item.createdAt, item.active);
    }

    function isReposted(uint256 domainId, uint256 targetDomainId, uint64 targetPostId) external view returns (bool) {
        _requireDomain(domainId);
        return activeReposts[domainId][targetDomainId][targetPostId];
    }

    function nextPostId(uint256 domainId) external view returns (uint64) {
        _requireDomain(domainId);
        return _nextId(nextPostIds[domainId]);
    }

    function nextCommentId(uint256 domainId) external view returns (uint64) {
        _requireDomain(domainId);
        return _nextId(nextCommentIds[domainId]);
    }

    function nextRepostId(uint256 domainId) external view returns (uint64) {
        _requireDomain(domainId);
        return _nextId(nextRepostIds[domainId]);
    }

    function isFollowing(uint256 domainId, uint256 targetDomainId) external view returns (bool) {
        _requireDomain(domainId);
        _requireDomain(targetDomainId);
        return following[domainId][targetDomainId];
    }

    function getFollowing(uint256 domainId, uint64 cursor, uint8 limit) external view returns (
        uint256[] memory page,
        uint64 nextCursor,
        bool hasMore
    ) {
        _requireDomain(domainId);
        if (limit == 0 || limit > MAX_FEED_PAGE) revert PageTooLarge();

        uint256 length = followingLists[domainId].length;
        uint256 end = cursor == type(uint64).max ? length : cursor;
        if (end > length) end = length;

        uint256 count = end < limit ? end : limit;
        page = new uint256[](count);
        for (uint256 i; i < count; ++i) {
            page[i] = followingLists[domainId][end - 1 - i];
        }

        nextCursor = uint64(end - count);
        hasMore = end > count;
    }

    function follow(uint256 domainId, uint256 targetDomainId) external {
        _requireOwner(domainId);
        _requireDomain(targetDomainId);
        if (domainId == targetDomainId) revert SelfFollow();
        if (following[domainId][targetDomainId]) revert AlreadyFollowing();

        following[domainId][targetDomainId] = true;
        followingLists[domainId].push(targetDomainId);
        followingIndex[domainId][targetDomainId] = followingLists[domainId].length;
        profiles[domainId].followingCount += 1;
        profiles[targetDomainId].followersCount += 1;

        emit Followed(domainId, targetDomainId);
    }

    function unfollow(uint256 domainId, uint256 targetDomainId) external {
        _requireOwner(domainId);
        _requireDomain(targetDomainId);
        if (!following[domainId][targetDomainId]) revert NotFollowing();

        uint256 index = followingIndex[domainId][targetDomainId] - 1;
        uint256 lastIndex = followingLists[domainId].length - 1;

        if (index != lastIndex) {
            uint256 lastDomainId = followingLists[domainId][lastIndex];
            followingLists[domainId][index] = lastDomainId;
            followingIndex[domainId][lastDomainId] = index + 1;
        }

        followingLists[domainId].pop();
        delete followingIndex[domainId][targetDomainId];
        delete following[domainId][targetDomainId];
        profiles[domainId].followingCount -= 1;
        profiles[targetDomainId].followersCount -= 1;

        emit Unfollowed(domainId, targetDomainId);
    }

    function getPost(uint256 postDomainId, uint64 postId) external view returns (
        uint256 authorDomainId,
        string memory content,
        uint48 createdAt,
        uint48 editedAt,
        uint8 commentMode
    ) {
        Post storage post = posts[postDomainId][postId];
        if (post.createdAt == 0) revert InvalidPost();
        return (post.authorDomainId, post.content, post.createdAt, post.editedAt, post.commentMode);
    }

    function getComment(uint256 commentDomainId, uint64 commentId) external view returns (
        uint256 authorDomainId,
        uint256 postDomainId,
        uint64 postId,
        uint256 parentCommentDomainId,
        uint64 parentCommentId,
        string memory content,
        uint48 createdAt,
        uint48 editedAt
    ) {
        Comment storage comment = comments[commentDomainId][commentId];
        if (comment.createdAt == 0) revert InvalidComment();
        return (
            comment.authorDomainId,
            comment.postDomainId,
            comment.postId,
            comment.parentCommentDomainId,
            comment.parentCommentId,
            comment.content,
            comment.createdAt,
            comment.editedAt
        );
    }

    function getPostComments(uint256 postDomainId, uint64 postId, uint64 cursor, uint8 limit) external view returns (
        ObjectRef[] memory page,
        uint64 nextCursor,
        bool hasMore
    ) {
        if (posts[postDomainId][postId].createdAt == 0) revert InvalidPost();
        return _pageCommentRefs(postComments[postDomainId][postId], cursor, limit);
    }

    function getCommentReplies(uint256 commentDomainId, uint64 commentId, uint64 cursor, uint8 limit) external view returns (
        ObjectRef[] memory page,
        uint64 nextCursor,
        bool hasMore
    ) {
        if (comments[commentDomainId][commentId].createdAt == 0) revert InvalidComment();
        return _pageCommentRefs(commentReplies[commentDomainId][commentId], cursor, limit);
    }

    function getFeed(uint256 domainId, uint64 cursor, uint8 limit) external view returns (
        ActivityView[] memory page,
        uint64 nextCursor,
        bool hasMore
    ) {
        _requireDomain(domainId);
        if (limit == 0 || limit > MAX_FEED_PAGE) revert PageTooLarge();

        uint256 length = activityFeed[domainId].length;
        uint256 end = cursor == type(uint64).max ? length : cursor;
        if (end > length) end = length;

        uint256 count = end < limit ? end : limit;
        page = new ActivityView[](count);
        for (uint256 i; i < count; ++i) {
            uint256 index = end - 1 - i;
            Activity storage activity = activityFeed[domainId][index];
            page[i] = ActivityView({
                activityId: uint64(index) + 1,
                objectDomainId: activity.objectDomainId,
                objectId: activity.objectId,
                timestamp: activity.timestamp,
                eventType: activity.eventType
            });
        }

        nextCursor = uint64(end - count);
        hasMore = end > count;
    }

    function getFeedLength(uint256 domainId) external view returns (uint256) {
        _requireDomain(domainId);
        return activityFeed[domainId].length;
    }

    function getDailyUsage(uint256 domainId) external view returns (uint8 used, uint8 maximum, uint16 maxCharacters, uint48 resetsAt, uint8 commentUsed, uint8 commentMaximum) {
        _requireDomain(domainId);
        uint8 tier = _tierOfView(domainId);
        uint32 day = uint32(block.timestamp / 1 days);
        Quota storage quota = dailyQuota[domainId];
        Quota storage commentQuota = dailyCommentQuota[domainId];
        used = quota.day == day ? quota.count : 0;
        maximum = _maxDailyPosts(tier);
        maxCharacters = _maxPostLength(tier);
        resetsAt = uint48((uint256(day) + 1) * 1 days);
        commentUsed = commentQuota.day == day ? commentQuota.count : 0;
        commentMaximum = maximum;
    }

    function _requireDomain(uint256 domainId) private view {
        IPetoronDomainCore(pdnCore).ownerOf(domainId);
    }

    function _requireOwner(uint256 domainId) private view {
        if (IPetoronDomainCore(pdnCore).ownerOf(domainId) != msg.sender) revert NotDomainOwner();
    }

    function _tierOf(uint256 domainId) private returns (uint8) {
        if (IPetoronDomainCore(pdnCore).isVerified(domainId)) return TIER_VERIFIED;
        uint8 cached = cachedTier[domainId];
        if (cached != 0) return cached - 1;
        uint256 length = bytes(IPetoronDomainCore(pdnCore).canonicalNameOf(domainId)).length;
        uint8 tier = length <= 11 ? TIER_PAID : TIER_FREE;
        cachedTier[domainId] = tier + 1;
        return tier;
    }

    function _tierOfView(uint256 domainId) private view returns (uint8) {
        if (IPetoronDomainCore(pdnCore).isVerified(domainId)) return TIER_VERIFIED;
        uint8 cached = cachedTier[domainId];
        if (cached != 0) return cached - 1;
        uint256 length = bytes(IPetoronDomainCore(pdnCore).canonicalNameOf(domainId)).length;
        return length <= 11 ? TIER_PAID : TIER_FREE;
    }

    function _maxDailyPosts(uint8 tier) private pure returns (uint8) {
        if (tier == TIER_VERIFIED) return 21;
        if (tier == TIER_PAID) return 14;
        return 3;
    }

    function _maxPostLength(uint8 tier) private pure returns (uint16) {
        if (tier == TIER_VERIFIED) return 500;
        if (tier == TIER_PAID) return 280;
        return 120;
    }

    function _consumeQuota(Quota storage quota, uint8 maximum) private {
        uint32 day = uint32(block.timestamp / 1 days);
        if (quota.day != day) {
            quota.day = day;
            quota.count = 0;
        }
        if (quota.count >= maximum) revert DailyLimitReached();
        quota.count += 1;
    }

    function _validateText(string calldata content, uint16 maximum) private pure {
        bytes memory data = bytes(content);
        uint256 length = data.length;
        if (length == 0) revert InvalidText();

        uint256 i;
        uint256 characters;
        while (i < length) {
            uint8 a = uint8(data[i]);
            if (a <= 0x7f) {
                i += 1;
            } else if (a >= 0xc2 && a <= 0xdf) {
                if (i + 1 >= length || !_continuation(uint8(data[i + 1]))) revert InvalidText();
                i += 2;
            } else if (a == 0xe0) {
                if (i + 2 >= length) revert InvalidText();
                uint8 b = uint8(data[i + 1]);
                uint8 c = uint8(data[i + 2]);
                if (b < 0xa0 || b > 0xbf || !_continuation(c)) revert InvalidText();
                i += 3;
            } else if ((a >= 0xe1 && a <= 0xec) || (a >= 0xee && a <= 0xef)) {
                if (i + 2 >= length || !_continuation(uint8(data[i + 1])) || !_continuation(uint8(data[i + 2]))) revert InvalidText();
                i += 3;
            } else if (a == 0xed) {
                if (i + 2 >= length) revert InvalidText();
                uint8 b = uint8(data[i + 1]);
                if (b < 0x80 || b > 0x9f || !_continuation(uint8(data[i + 2]))) revert InvalidText();
                i += 3;
            } else if (a == 0xf0) {
                if (i + 3 >= length) revert InvalidText();
                uint8 b = uint8(data[i + 1]);
                if (b < 0x90 || b > 0xbf || !_continuation(uint8(data[i + 2])) || !_continuation(uint8(data[i + 3]))) revert InvalidText();
                i += 4;
            } else if (a >= 0xf1 && a <= 0xf3) {
                if (i + 3 >= length || !_continuation(uint8(data[i + 1])) || !_continuation(uint8(data[i + 2])) || !_continuation(uint8(data[i + 3]))) revert InvalidText();
                i += 4;
            } else if (a == 0xf4) {
                if (i + 3 >= length) revert InvalidText();
                uint8 b = uint8(data[i + 1]);
                if (b < 0x80 || b > 0x8f || !_continuation(uint8(data[i + 2])) || !_continuation(uint8(data[i + 3]))) revert InvalidText();
                i += 4;
            } else {
                revert InvalidText();
            }

            characters += 1;
            if (characters > maximum) revert TextTooLong();
        }
    }

    function _continuation(uint8 value) private pure returns (bool) {
        return value >= 0x80 && value <= 0xbf;
    }

    function _pageCommentRefs(ObjectRef[] storage refs, uint64 cursor, uint8 limit) private view returns (
        ObjectRef[] memory page,
        uint64 nextCursor,
        bool hasMore
    ) {
        if (limit == 0 || limit > MAX_FEED_PAGE) revert PageTooLarge();
        uint256 length = refs.length;
        uint256 end = cursor == type(uint64).max ? length : cursor;
        if (end > length) end = length;
        uint256 count = end < limit ? end : limit;
        page = new ObjectRef[](count);
        for (uint256 i; i < count; ++i) {
            page[i] = refs[end - 1 - i];
        }
        nextCursor = uint64(end - count);
        hasMore = end > count;
    }

    function _addActivity(
        uint256 domainId,
        uint8 eventType,
        uint256 objectDomainId,
        uint64 objectId,
        uint48 timestamp
    ) private {
        Activity[] storage feed = activityFeed[domainId];
        uint64 activityId = uint64(feed.length) + 1;
        feed.push(Activity({
            objectDomainId: objectDomainId,
            objectId: objectId,
            timestamp: timestamp,
            eventType: eventType
        }));
        emit ActivityAdded(domainId, activityId, eventType, objectDomainId, objectId, timestamp);
    }

    function _nextId(uint64 current) private pure returns (uint64) {
        return current == 0 ? 1 : current;
    }
}
