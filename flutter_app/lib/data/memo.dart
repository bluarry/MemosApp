import 'package:mime/mime.dart';

typedef Json = Map<String, dynamic>;

enum MemoField { content, visibility, attachments, pinned, state }

class Attachment {
  const Attachment({
    required this.id,
    required this.name,
    required this.type,
    this.path,
    this.url,
    this.remote,
  });

  factory Attachment.fromJson(Json json) => Attachment(
    id: json['id'] as String,
    name: json['name'] as String,
    type: json['type'] as String,
    path: json['path'] as String?,
    url: json['url'] as String?,
    remote: json['remote'] as Json?,
  );

  final String id, name, type;
  final String? path, url;
  final Json? remote;
  String get mimeType {
    final value = type.split(';').first.trim().toLowerCase();
    return value.isEmpty || value == 'application/octet-stream'
        ? lookupMimeType(name) ?? 'application/octet-stream'
        : value;
  }

  bool get isImage => mimeType.startsWith('image/');

  Json toJson() => {
    'id': id,
    'name': name,
    'type': type,
    'path': path,
    'url': url,
    'remote': remote,
  };
}

typedef MemoReaction = ({String name, String creator, String type});

class Memo {
  const Memo({
    required this.id,
    required this.content,
    required this.created,
    required this.updated,
    this.remoteId,
    this.pinned = false,
    this.archived = false,
    this.deleted = false,
    this.pending = false,
    this.changes = const {},
    this.visibility = 'PRIVATE',
    this.attachments = const [],
    this.serverTags = const [],
    this.location,
    this.author,
    this.creator,
    this.parent,
    this.space,
    this.reactions = const [],
    this.commentCount = 0,
    this.bookmarked = false,
  });

  factory Memo.fromJson(Json json) => Memo(
    id: json['id'] as String,
    remoteId: json['remoteId'] as String?,
    content: json['content'] as String,
    created: DateTime.parse(json['created'] as String),
    updated: DateTime.parse(json['updated'] as String),
    pinned: json['pinned'] == true,
    archived: json['archived'] == true,
    deleted: json['deleted'] == true,
    pending: json['pending'] == true,
    changes: (json['changes'] as List? ?? [])
        .map((name) => MemoField.values.byName(name as String))
        .toSet(),
    visibility: json['visibility'] as String? ?? 'PRIVATE',
    attachments: (json['attachments'] as List? ?? [])
        .cast<Json>()
        .map(Attachment.fromJson)
        .toList(),
    serverTags: (json['serverTags'] as List? ?? []).cast<String>(),
    location: json['location'] as Json?,
    author: json['author'] as String?,
    creator: json['creator'] as String?,
    parent: json['parent'] as String?,
    space: json['space'] as String?,
    reactions: [
      for (final reaction in (json['reactions'] as List? ?? []).cast<Json>())
        (
          name: reaction['name'] as String,
          creator: reaction['creator'] as String,
          type: reaction['type'] as String,
        ),
    ],
    commentCount: json['commentCount'] as int? ?? 0,
    bookmarked: json['bookmarked'] == true,
  );

  final String id, content, visibility;
  final String? remoteId, author;
  final String? creator, parent, space;
  final List<MemoReaction> reactions;
  final int commentCount;
  final bool bookmarked;
  final DateTime created, updated;
  final bool pinned, archived, deleted, pending;
  final Set<MemoField> changes;
  final List<Attachment> attachments;
  final List<String> serverTags;
  final Json? location;
  bool get keepOnPull => pending || deleted;

  Memo markDeleted({required bool onServer, required DateTime at}) => Memo(
    id: id,
    remoteId: remoteId,
    content: '',
    created: created,
    updated: at,
    deleted: true,
    pending: onServer,
    parent: parent,
  );

  static final _tag = RegExp(
    r'(?:^|\s)#([\p{L}\p{M}\p{N}_-]+(?:/[\p{L}\p{M}\p{N}_-]+)*)',
    unicode: true,
  );
  Set<String> get tags => {
    ...serverTags,
    ..._tag.allMatches(content).map((match) => match[1]!),
  };

  Memo copyWith({
    String? id,
    String? content,
    String? remoteId,
    DateTime? updated,
    bool? pinned,
    bool? archived,
    bool? deleted,
    bool? pending,
    Set<MemoField>? changes,
    String? visibility,
    List<Attachment>? attachments,
    String? author,
  }) => Memo(
    id: id ?? this.id,
    remoteId: remoteId ?? this.remoteId,
    content: content ?? this.content,
    created: created,
    updated: updated ?? this.updated,
    pinned: pinned ?? this.pinned,
    archived: archived ?? this.archived,
    deleted: deleted ?? this.deleted,
    pending: pending ?? this.pending,
    changes: changes ?? this.changes,
    visibility: visibility ?? this.visibility,
    attachments: attachments ?? this.attachments,
    serverTags: content != null && content != this.content
        ? const []
        : serverTags,
    location: location,
    author: author ?? this.author,
    creator: creator,
    parent: parent,
    space: space,
    reactions: reactions,
    commentCount: commentCount,
    bookmarked: bookmarked,
  );

  Json toJson() => {
    'id': id,
    'remoteId': remoteId,
    'content': content,
    'created': created.toUtc().toIso8601String(),
    'updated': updated.toUtc().toIso8601String(),
    'pinned': pinned,
    'archived': archived,
    'deleted': deleted,
    'pending': pending,
    'changes': changes.map((field) => field.name).toList(),
    'visibility': visibility,
    'attachments': attachments.map((file) => file.toJson()).toList(),
    'serverTags': serverTags,
    'location': location,
    'author': author,
    'creator': creator,
    'parent': parent,
    'space': space,
    if (reactions.isNotEmpty)
      'reactions': [
        for (final reaction in reactions)
          {
            'name': reaction.name,
            'creator': reaction.creator,
            'type': reaction.type,
          },
      ],
    'commentCount': commentCount,
    'bookmarked': bookmarked,
  };
}

enum ApiVersion { legacy, versioned, calendar }

class Account {
  const Account(this.id, this.url, this.user, this.label, this.api);

  factory Account.fromJson(Json json) => Account(
    json['id'] as String,
    json['url'] as String,
    json['user'] as String,
    json['label'] as String,
    ApiVersion.values.byName(json['api'] as String),
  );

  final String id, url, user, label;
  final ApiVersion api;
  Json toJson() => {
    'id': id,
    'url': url,
    'user': user,
    'label': label,
    'api': api.name,
  };
}
