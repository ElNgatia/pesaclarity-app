import 'answer.dart';
import 'context.dart';
import 'understanding.dart';

/// A saved conversation, newest change last.
class AskConversation {
  const AskConversation({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.context = AskContext.empty,
    this.lastReply,
  });

  final int id;
  final String title;
  final DateTime createdAt;
  final DateTime updatedAt;
  final AskContext context;

  /// The latest reply's answer, for the list's second line.
  final AskAnswer? lastReply;
}

enum AskRole { person, reply }

/// One saved question or reply.
class AskMessage {
  const AskMessage({
    required this.role,
    required this.text,
    required this.createdAt,
    this.id,
    this.understanding,
    this.answer,
  });

  final int? id;
  final AskRole role;
  final String text;
  final DateTime createdAt;
  final Understanding? understanding;
  final AskAnswer? answer;

  AskMessage withAnswer(AskAnswer answer) => AskMessage(
    id: id,
    role: role,
    text: text,
    createdAt: createdAt,
    understanding: understanding,
    answer: answer,
  );
}
