import 'package:hive/hive.dart';

class Message extends HiveObject {
  final String id;
  final String content;
  final bool isUser;
  final DateTime timestamp;
  final bool isStreaming;

  /// True when the reply was cut short by the user or a failure, so the text
  /// on screen is not a finished answer. Appended as field 5 for old records.
  final bool wasStopped;

  /// True when this message could not be written to storage. In-memory only:
  /// it is deliberately absent from [toJson] and the Hive adapter so old
  /// records keep their field ids and a reloaded message starts unflagging.
  final bool saveFailed;

  Message({
    required this.id,
    required this.content,
    required this.isUser,
    required this.timestamp,
    this.isStreaming = false,
    this.wasStopped = false,
    this.saveFailed = false,
  });

  Message copyWith({
    String? id,
    String? content,
    bool? isUser,
    DateTime? timestamp,
    bool? isStreaming,
    bool? wasStopped,
    bool? saveFailed,
  }) {
    return Message(
      id: id ?? this.id,
      content: content ?? this.content,
      isUser: isUser ?? this.isUser,
      timestamp: timestamp ?? this.timestamp,
      isStreaming: isStreaming ?? this.isStreaming,
      wasStopped: wasStopped ?? this.wasStopped,
      saveFailed: saveFailed ?? this.saveFailed,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'content': content,
    'isUser': isUser,
    'timestamp': timestamp.millisecondsSinceEpoch,
    'wasStopped': wasStopped,
  };

  factory Message.fromJson(Map<String, dynamic> json) => Message(
    id: json['id'] as String,
    content: json['content'] as String,
    isUser: json['isUser'] as bool,
    timestamp: DateTime.fromMillisecondsSinceEpoch(json['timestamp'] as int),
    wasStopped: json['wasStopped'] as bool? ?? false,
  );
}

class MessageAdapter extends TypeAdapter<Message> {
  @override
  final int typeId = 0;

  @override
  Message read(BinaryReader reader) {
    final numFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numFields; i++)
        i: reader.read(),
    };
    return Message(
      id: fields[0] as String,
      content: fields[1] as String,
      isUser: fields[2] as bool,
      timestamp: fields[3] as DateTime,
      isStreaming: numFields > 4 ? (fields[4] as bool?) ?? false : false,
      wasStopped: numFields > 5 ? (fields[5] as bool?) ?? false : false,
    );
  }

  @override
  void write(BinaryWriter writer, Message obj) {
    writer.writeByte(6);
    writer.write(obj.id);
    writer.write(obj.content);
    writer.write(obj.isUser);
    writer.write(obj.timestamp);
    writer.write(obj.isStreaming);
    writer.write(obj.wasStopped);
  }
}
