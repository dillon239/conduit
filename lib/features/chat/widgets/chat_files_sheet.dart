import 'package:conduit/l10n/app_localizations.dart';
import 'package:conduit/shared/theme/theme_extensions.dart';
import 'package:conduit/shared/widgets/themed_sheets.dart';
import 'package:conduit_core/features/auth/providers/unified_auth_providers.dart';
import 'package:conduit_core/models/chat_message.dart';
import 'package:conduit_core/providers/app_providers.dart';
import 'package:conduit_core/features/chat/utils/file_utils.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

import 'enhanced_attachment.dart';

Future<void> showChatFilesSheet(
  BuildContext context,
  WidgetRef ref,
  List<ChatMessage> messages,
) async {
  final ids = conversationFileIds(messages);
  final api = ref.read(apiServiceProvider);
  final userId = ref.read(currentUserProvider2)?.id;
  if (api == null || userId == null || ids.isEmpty) return;

  await ThemedSheets.showCustom<void>(
    context: context,
    useSafeArea: true,
    builder: (context) => Consumer(
      builder: (context, ref, _) {
        final l10n = AppLocalizations.of(context)!;
        final current =
            identical(ref.watch(apiServiceProvider), api) &&
            ref.watch(currentUserProvider2)?.id == userId;
        return ConduitModalSheetSurface(
          child: SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.55,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.files, style: context.conduitTheme.headingSmall),
                const SizedBox(height: 16),
                Expanded(
                  child: ListView.separated(
                    itemCount: current ? ids.length : 0,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) => EnhancedAttachment(
                      key: ValueKey(ids[index]),
                      attachmentId: ids[index],
                      constraints: const BoxConstraints(maxHeight: 150),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
