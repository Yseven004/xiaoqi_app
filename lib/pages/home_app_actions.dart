part of 'home_page.dart';

extension _AppActions on _HomePageState {
  Future<Map<String,dynamic>> _appAction(AppCommand command,{required String operationId,
      required String conversationId,required bool Function() active,
      required int? learningTaskId,required AiConversationMessage? previousAnswer})async{
    final cloud=CapabilityCloudSync.instance;
    bool current()=>mounted&&active();
    bool enabled(String id)=>cloud.toolAvailable(id)&&cloud.builtinSkillSettings.value?[id]!=false;
    if(command.action.area==AppArea.plans&&_scheduledTasks==null){
      await _openScheduledStorage();
    }
    final actions=AppActionService(
      active:current,enabled:enabled,cloud:cloud,books:_bookLibrary,history:_historyService,
      conversationId:conversationId,schedules:_scheduledTasks,
      learningTaskId:learningTaskId,previousAnswer:previousAnswer,
      present:(page,id)=>_presentAppPage(page,id,current),
      confirm:(title,detail)async{
        if(!current()||!mounted||ModalRoute.of(context)?.isCurrent!=true)return false;
        _dismissComposerFocus();
        final revision=cloud.emailSessionRevision.value;
        return await showDialog<bool>(context:context,builder:(dialog)=>guardPrivateAnnotationContent(
          revision,AlertDialog(
            title:Text(title),scrollable:true,content:Text(detail),
            actions:[
              TextButton(onPressed:()=>Navigator.pop(dialog,false),child:const Text('取消')),
              FilledButton(onPressed:()=>Navigator.pop(dialog,true),child:Text('确认$title')),
            ],
          )))??false;
      },
      isChatBusy:(record)=>_pendingCapabilityTask(record)?.agentTaskPending==true,
      shareNotePdf:(id,revision)async{
        if(!current()||!mounted||ModalRoute.of(context)?.isCurrent!=true)return false;
        final result=Completer<bool?>();
        void finish(bool? value){
          if(!result.isCompleted)result.complete(value);
        }
        final captured=cloud.emailSessionRevision.value;
        final route=Navigator.of(context).push<Object?>(MaterialPageRoute(
          builder:(_)=>guardPrivateAnnotationContent(captured,
            NoteEditorPage(noteId:id,pdfRequest:(revision:revision,
              active:()=>current()&&enabled(noteEditorId)&&enabled(superNotesId),
              finish:finish)))));
        unawaited(route.then<void>((_)=>finish(null),onError:(_)=>finish(false)));
        return result.future;
      },
      deleteChat:(record)async{
        if(!current()||record.id==_conversation?.id)throw StateError('当前会话已变化');
        await _cancelReplyBeforeConversationDelete(record);
        if(!current()||record.id==_conversation?.id)throw StateError('当前会话已变化');
        await _historyService.delete([record.id]);
        if(current())_clearDeletedConversation(record);
      },
      onChanged:(action){
        if(!current())return;
        if(action==AppAction.removeTask)_onLearningTasksRemoved({command.args['id'] as int});
        if((action.area==AppArea.knowledge||action.area==AppArea.tasks)&&_conversation!=null){
          unawaited(_loadConversationLearningTask(_conversation!));
        }
      },
    );
    final result=await actions.execute(command,operationId:operationId);
    if(current()&&result['ok']==true&&command.args['key']==conversationId &&
        const {AppAction.renameChat,AppAction.pinChat}.contains(command.action)){
      final stored=await _historyService.get(conversationId);
      if(current()&&stored!=null&&_conversation?.id==conversationId){
        _conversation=_conversation!.copyWith(title:stored.title,
          titleRevision:stored.titleRevision,isPinned:stored.isPinned);
      }
    }
    return result;
  }

  /// Return after navigation, not after editing or sharing. Those decisions
  /// are owned by the existing page and are never inferred from a route pop.
  Future<bool> _presentAppPage(AppPage page,int? id,bool Function() current)async{
    if(!current()||!mounted||ModalRoute.of(context)?.isCurrent!=true)return false;
    _dismissComposerFocus();
    final revision=CapabilityCloudSync.instance.emailSessionRevision.value;
    void push(Widget screen){
      unawaited(Navigator.of(context).push<Object?>(MaterialPageRoute(
        builder:(_)=>guardPrivateAnnotationContent(revision,screen))));
    }
    switch(page){
      case AppPage.tasks:
        if(_sidebarHostKey.currentState==null)return false;
        _openReadingSidebar();
      case AppPage.books:
      case AppPage.library:
        unawaited(_openBookLibraryFromSidebar(selectingBook:page==AppPage.books));
      case AppPage.knowledge:
        final store=await LearningSpaceStore.open();
        if(!(await store.knowledgeBases()).any((b)=>b.id==id)||!current()||!mounted)return false;
        unawaited(_openBookLibraryFromSidebar(initialBaseId:id));
      case AppPage.reading:
        final item=await _bookLibrary.getBookLibraryItem(id!);
        if(!current()||item==null||!_companionPreferences.enabled.value)return false;
        var ready=false;
        await _openLearningBook(item,isOriginCurrent:current,onReaderReady:()=>ready=true);
        return ready;
      case AppPage.notes:
        if(_notePanelOpen)return false;
        unawaited(_openNotesPanel());
      case AppPage.editNote:
        final note=await DatabaseService().getNoteById(id!);
        if(!current()||note==null||note.isDeleted!=0||!canOpenNoteEditor(note))return false;
        push(NoteEditorPage(noteId:id));
      case AppPage.drawing:
        if(_conversation==null||_attachments.length>=9)return false;
        unawaited(_openDrawingBoard());
      case AppPage.schedule:unawaited(_showSchedules());
      case AppPage.market:unawaited(_openExtensionMarket());
      case AppPage.settings:
      case AppPage.backup:
        return await widget.openSettingsPage?.call(data:page==AppPage.backup)??false;
      case AppPage.account:push(const PiAccountPage());
      case AppPage.profile:push(PiProfileEditorPage(profiles:PiProfileStore.instance));
      case AppPage.usage:push(const AgentUsagePage());
      case AppPage.notifications:push(const PiProductMessagesPage());
      case AppPage.memory:push(const AgentMemoryPage());
      case AppPage.scanner:
        if(!OfficialToolScope.canUse(context,readingPluginId)||!OfficialToolScope.canUse(context,isbnScannerId))return false;
        // Once presented the user owns the scanner. The chat reply can finish
        // before they grant camera access, type an ISBN or choose a result.
        unawaited(scanAndSaveBook(context,_bookLibrary,canCommit:()=>mounted &&
          CapabilityCloudSync.instance.emailSessionRevision.value==revision &&
          OfficialToolScope.canUse(context,readingPluginId) &&
          OfficialToolScope.canUse(context,isbnScannerId)));
      case AppPage.share:
        final record=_conversation;
        if(record==null)return false;
        final rounds=ChatShareRound.fromConversation(record);
        final last=rounds.lastOrNull;
        if(last==null)return false;
        final message=record.messages.where((m)=>m.id==last.messageId).firstOrNull;
        if(message==null)return false;
        unawaited(_shareReply(message));
    }
    return true;
  }
}
