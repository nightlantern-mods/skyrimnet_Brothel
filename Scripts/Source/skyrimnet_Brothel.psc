Scriptname skyrimnet_Brothel extends MCM_ConfigBase
{Brothel run by the player. A chosen interior cell is the brothel; registered workers serve the
customers there, several pairs at once if the MCM allows. Settings live in
MCM/Settings/skyrimnet_Brothel.ini.}

; Records of this plugin, looked up by FormID so the quest needs no property links.
Int Property CustomerBaseID = 0x801 AutoReadOnly
Int Property CustomerFemaleBaseID = 0x825 AutoReadOnly
String Property PluginName = "skyrimnet_Brothel.esp" AutoReadOnly
String Property SceneHook = "skyrimnet_Brothel" AutoReadOnly

; The MCM's customer count runs from 1 to this.
Int Property MaxCustomers = 10 AutoReadOnly
Int Property MaxWorkers = 64 AutoReadOnly

; A deal that never reaches its scene, or a scene whose end hook never comes, is cleared after
; these many seconds by the watchdog.
Float Property BusyTimeoutSeconds = 300.0 AutoReadOnly
Float Property SceneTimeoutSeconds = 1800.0 AutoReadOnly
Float Property WatchdogSeconds = 30.0 AutoReadOnly

; How far from the worker a free bed is looked for when the bed mode is "always". The height reach
; covers the rooms upstairs in an inn, which SexLab's own search (512) misses.
Float Property BedSearchRadius = 4096.0 AutoReadOnly
Float Property BedSearchRadiusZ = 2048.0 AutoReadOnly
; SexLab's bed types (sslThreadLibrary): 1 bedroll, 2 single, 3 double.
Int Property BedTypeBedroll = 1 AutoReadOnly
; The engine's form type number for furniture, for po3's FindAllReferencesOfFormType.
Int Property FormTypeFurniture = 40 AutoReadOnly
; Pairs without a bed start at least this far from the other pairs' scenes when they can.
Float Property SceneSpacing = 250.0 AutoReadOnly
; How close the customer comes to the worker to talk.
; Close enough to talk: within earshot, not face to face. A brothel is no back alley; nobody needs
; to whisper, and walking up close made the two push into each other around furniture.
Float Property TalkDistance = 210.0 AutoReadOnly ; about 3 m
; Farther apart than this while they talk (the player walked off with one, another mod moved one):
; the one who walked over walks back.
Float Property DriftDistance = 1000.0 AutoReadOnly
; How long the walk over may take, and how long the walker may stop getting closer, before he is
; placed in front of the other one (see ApproachWorker).
Float Property ApproachTimeoutSeconds = 20.0 AutoReadOnly
Float Property ApproachStuckSeconds = 6.0 AutoReadOnly
; The sex framework in use (see DetectFramework). This script names no SexLab or OStim type: a
; player may have only one of them, and a script naming a type that does not exist cannot be
; linked. Each call that depends on the framework goes to skyrimnet_BrothelSL (both SexLab
; versions), skyrimnet_BrothelSLP (P+), skyrimnet_BrothelSL16 (1.6x) or skyrimnet_BrothelOS (OStim),
; with SexLab's API handed around as a Quest.
Bool legacySexLab
Bool useOStim
Bool hasOStim
Quest sexLabApi

Cell brothelCell
Actor[] customers
Actor[] workers
Int workerCount

Int serveKey
Int registerKey
Int playerServeKey

; skyrimnet_Brothel_PlayerOfferMsg: the player's accept / refuse box.
Int Property PlayerOfferMsgID = 0x803 AutoReadOnly
; Phrases with names in them (see AnnounceApproach). JsonUtil paths start in
; Data/SKSE/Plugins/StorageUtilData/, hence the "../".
String Property StringsFile = "../skyrimnet_Brothel/strings.json" AutoReadOnly

; Deals in progress, one slot per worker-customer pair: up to MaxConcurrentWorkers workers (MCM)
; plus the player. Each slot carries a serial so a serving thread whose slot was cleared and
; reused by a newer deal can tell, and stops.
Int Property DealSlots = 13 AutoReadOnly
Int Property MaxConcurrentWorkers = 12 AutoReadOnly
Int Property DealFree = 0 AutoReadOnly
Int Property DealPending = 1 AutoReadOnly   ; the offer is made; waiting for the worker's answer
Int Property DealAccepted = 2 AutoReadOnly
Int Property DealRefused = 3 AutoReadOnly
Int Property DealApproaching = 4 AutoReadOnly ; reserved; the customer is walking over
Int Property DealInScene = 5 AutoReadOnly
Actor[] dealWorkers
Actor[] dealCustomers
Int[] dealStates
Int[] dealThreads
Bool[] dealOStim            ; the scene's framework, fixed when it starts: OStim, else SexLab
Int[] dealSerials
Float[] dealStarted
Int[] dealIdleRuns          ; watchdog runs in a row that found a scene's pair out of SexLab
; Paid up front the moment the offer is accepted (see PayForDeal): what the worker and the owner
; got, given back if the deal falls through before its scene.
Bool[] dealPaid
Int[] dealPaidWorker
Int[] dealPaidOwner
; The worker (or the player) made the offer and the customer answers (see WorkerSolicits).
Bool[] dealSolicited
; Real time the answering side (the worker, or the customer when invited) last finished a line
; while the deal awaited the answer (OnSkyrimNetAudioEnded); 0.0 when not yet.
Float[] dealAnsweredAt
ObjectReference[] dealBeds    ; the bed a pair's scene took, so no other pair takes it too
ObjectReference[] dealSpots   ; a marker where the customer stood before walking over
ObjectReference[] dealCenters ; where the pair's scene is: its bed, its spot or the worker
Int nextSerial

; One pair talks at a time (see AcquireTalk).
Bool talking
Float talkingSince
Float Property TalkTurnTimeoutSeconds = 120.0 AutoReadOnly
; The player's turn is not taken over before this: the player may take a while in the menus.
Float Property PlayerTalkTimeoutSeconds = 300.0 AutoReadOnly
; How long a wish for the turn holds the others back, should the player's request never get to it.
Float Property PlayerWaitTimeoutSeconds = 60.0 AutoReadOnly

; How long the worker has to accept or refuse in conversation before the scene starts anyway.
Float Property DealTimeoutSeconds = 60.0 AutoReadOnly

; MCM buttons only queue their action: the menu pauses the game, so the work runs once it closes.
; Several buttons pressed in one visit to the menu all wait in the queue and run in order.
String[] pendingActions
Int[] pendingSlots
Int pendingSlot = -1

Event OnInit()
	; MCM Helper and SkyUI register the menu from their own OnInit.
	Parent.OnInit()
	customers = new Actor[10]
	workers = new Actor[64]
	workerCount = 0
	Setup()
EndEvent

; Called by the player alias on every save load: key and mod-event registrations do not survive one,
; and no deal or scene in progress does either.
Function Setup()
	topicNamesLogged = False
	DetectFramework()
	GrowCustomerSlots()
	GrowVisitorSlots()
	GrowBrothelSlots()
	ResetDeals()
	talking = False
	pickingBed = False
	RegisterKeys()
	RegisterForModEvent("HookAnimationEnd_" + SceneHook, "OnBrothelSceneEnd")
	RegisterForModEvent("ostim_thread_end", "OnOStimThreadEnd")
	RegisterForModEvent("skyrimnet_BrothelChoices_ReplyChosen", "OnChoicesReplyChosen")
	RegisterForModEvent("skyrimnet_BrothelChoices_Ended", "OnChoicesEnded")
	RegisterForModEvent("skyrimnet_Brothel_FamilyReact", "OnFamilyReact")
	RegisterForModEvent("SkyrimNet_AudioEnded", "OnSkyrimNetAudioEnded")
	RegisterActions()
	DetectLedger()
	; The count shown in the MCM lives in its settings file, not in the save: another save's count
	; would show after a load.
	DropMissingWorkers()
	ShowWorkerCount()
	SyncOwnerState()
	; Customers no brothel keeps track of (see RemoveStrayCustomers) go when a save loads near them.
	RemoveStrayCustomers()
	SyncBrothelGross()
	ownerNextAt = Utility.GetCurrentRealTime() + OwnerIntervalSeconds()
	solicitNextAt = Utility.GetCurrentRealTime() + SolicitIntervalSeconds()
	chatNextAt = Utility.GetCurrentRealTime() + ChatIntervalSeconds()
	ScheduleNextUpdate()
	ScheduleVisitors()
	ShowVisitorStatus()
	ShowBrothelCount()
	; The player may have saved in another brothel than the current one.
	SwitchToPlayersBrothel()
	GivePower()
EndFunction

; SkyrimNet actions that let the worker answer the customer from the conversation itself.
Function RegisterActions()
	SkyrimNetApi.RegisterAction("AcceptCustomerOffer", \
		"Accept the paying customer's offer and take them to bed right now. Use this only when you have agreed to their offer in the conversation.", \
		"skyrimnet_Brothel", "Deal_IsEligible", "skyrimnet_Brothel", "AcceptCustomerOffer_Execute", \
		"", "PAPYRUS", 1, "")
	SkyrimNetApi.RegisterAction("RefuseCustomerOffer", \
		"Turn down the paying customer's offer. Use this only when you have refused them in the conversation.", \
		"skyrimnet_Brothel", "Refuse_IsEligible", "skyrimnet_Brothel", "RefuseCustomerOffer_Execute", \
		"", "PAPYRUS", 1, "")
	; The other way round: a worker (or the player) offers a customer their company, and he answers.
	SkyrimNetApi.RegisterAction("AcceptWorkerOffer", \
		"Agree to the worker's offer of their company tonight and pay them. Use this only when you have said yes to them in the conversation.", \
		"skyrimnet_Brothel", "Solicit_IsEligible", "skyrimnet_Brothel", "AcceptWorkerOffer_Execute", \
		"", "PAPYRUS", 1, "")
	SkyrimNetApi.RegisterAction("DeclineWorkerOffer", \
		"Turn down the worker's offer of their company tonight. Use this only when you have said no to them in the conversation.", \
		"skyrimnet_Brothel", "Solicit_IsEligible", "skyrimnet_Brothel", "DeclineWorkerOffer_Execute", \
		"", "PAPYRUS", 1, "")
EndFunction

Bool Function Solicit_IsEligible(Actor akActor, String contextJson, String paramsJson) Global
	skyrimnet_Brothel brothel = Brothel()
	Return brothel && brothel.SolicitPendingSlotOf(akActor) >= 0
EndFunction

Function AcceptWorkerOffer_Execute(Actor akActor, String contextJson, String paramsJson) Global
	skyrimnet_Brothel brothel = Brothel()
	If brothel
		brothel.AnswerSolicit(akActor, True)
	EndIf
EndFunction

Function DeclineWorkerOffer_Execute(Actor akActor, String contextJson, String paramsJson) Global
	skyrimnet_Brothel brothel = Brothel()
	If brothel
		brothel.AnswerSolicit(akActor, False)
	EndIf
EndFunction

; SkyrimNet sends SkyrimNet_AudioEnded (sender: the speaker) after each sentence it plays. A deal
; awaiting an answer notes when the answering side last finished one.
Event OnSkyrimNetAudioEnded(String eventName, String strArg, Float numArg, Form sender)
	Int i = 0
	While sender && i < DealSlots
		If dealStates[i] == DealPending && ((dealSolicited[i] && dealCustomers[i] == sender) || (!dealSolicited[i] && dealWorkers[i] == sender))
			dealAnsweredAt[i] = Utility.GetCurrentRealTime()
		EndIf
		i += 1
	EndWhile
EndEvent

; Whether the answering side has spoken and then been quiet for two seconds with no accept or
; decline action: the answer was given in words only. That happens when SkyrimNet refuses the
; action, as it does while the game is paused (a menu open at that moment); waiting out the full
; DealTimeoutSeconds then held every other pair up. The caller takes it as a yes.
Bool Function AnswerSpoken(Int slot)
	Return dealAnsweredAt[slot] > 0.0 && Utility.GetCurrentRealTime() - dealAnsweredAt[slot] >= 2.0
EndFunction

; The deal in which this customer owes an answer to a worker's (or the player's) offer, or -1.
Int Function SolicitPendingSlotOf(Actor akActor)
	Int i = 0
	While akActor && i < DealSlots
		If dealStates[i] == DealPending && dealSolicited[i] && dealCustomers[i] == akActor
			Return i
		EndIf
		i += 1
	EndWhile
	Return -1
EndFunction

Function AnswerSolicit(Actor akActor, Bool accepted)
	Int slot = SolicitPendingSlotOf(akActor)
	If slot < 0
		Return
	EndIf
	If accepted
		dealStates[slot] = DealAccepted
		PayForDeal(slot)
	Else
		dealStates[slot] = DealRefused
	EndIf
EndFunction

; Looked at on every load, as the player may have switched frameworks since the save, and when the
; MCM's choice changes. With only one of SexLab and OStim installed that one is used; with both, the
; MCM's "Sex framework" decides (SexLab by default) which one new scenes start in. A scene keeps the
; framework it started in (dealOStim), so a switch while scenes start or play leaves them be. SexLab's
; API is kept whenever SexLab is installed, for those scenes. 1.6x's SexLabUtil.GetVersion returns its
; own version (16601 for 1.66b); P+'s returns the version of its SKSE plugin, a far larger number (or
; 0 without the plugin, still P+).
Function DetectFramework()
	Bool hasSexLab = Game.IsPluginInstalled("SexLab.esm")
	hasOStim = Game.IsPluginInstalled("OStim.esp")
	useOStim = hasOStim && (!hasSexLab || GetModSettingInt("iFramework:General") == 1)
	sexLabApi = None
	legacySexLab = False
	Int version = 0
	If hasSexLab
		sexLabApi = skyrimnet_BrothelSL.API()
		version = skyrimnet_BrothelSL.Version()
		legacySexLab = version > 0 && version < 20000
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Frameworks: SexLab " + hasSexLab + " (version " + version + "), OStim " + hasOStim + "; new scenes use " + FrameworkName(useOStim))
	EndIf
EndFunction

String Function FrameworkName(Bool ostim)
	If ostim
		Return "OStim"
	ElseIf !sexLabApi
		Return "none"
	ElseIf legacySexLab
		Return "SexLab 1.6x"
	EndIf
	Return "SexLab P+"
EndFunction

Bool Function HasFramework()
	Return useOStim || sexLabApi
EndFunction

; Whether the actor is in a scene of either installed framework, the brothel's or another mod's: such
; an actor is busy.
Bool Function InScene(Actor who)
	Return (sexLabApi && skyrimnet_BrothelSL.IsActive(sexLabApi, who)) || (hasOStim && skyrimnet_BrothelOS.IsActive(who))
EndFunction

; Whether the actor is in a scene of this framework (OStim, else SexLab).
Bool Function InSceneOf(Bool ostim, Actor who)
	If ostim
		Return hasOStim && skyrimnet_BrothelOS.IsActive(who)
	EndIf
	Return sexLabApi && skyrimnet_BrothelSL.IsActive(sexLabApi, who)
EndFunction

; Whether the framework lets a scene use this bed (SexLab's own check; OStim has none, and the
; brothel keeps its own track of the beds in use).
Bool Function BedAvailable(ObjectReference bed, Bool ostim)
	If ostim
		Return True
	EndIf
	Return sexLabApi && skyrimnet_BrothelSL.IsBedAvailable(sexLabApi, bed)
EndFunction

skyrimnet_Brothel Function Brothel() Global
	Return Game.GetFormFromFile(0x802, "skyrimnet_Brothel.esp") as skyrimnet_Brothel
EndFunction

Bool Function Deal_IsEligible(Actor akActor, String contextJson, String paramsJson) Global
	skyrimnet_Brothel brothel = Brothel()
	Return brothel && brothel.IsAwaitingAnswerFrom(akActor)
EndFunction

; Refusing is offered to the LLM only when the MCM allows it.
Bool Function Refuse_IsEligible(Actor akActor, String contextJson, String paramsJson) Global
	skyrimnet_Brothel brothel = Brothel()
	Return brothel && brothel.CanRefuse() && brothel.IsAwaitingAnswerFrom(akActor)
EndFunction

Bool Function CanRefuse()
	Return GetModSettingBool("bAllowRefuse:General") && !GetModSettingBool("bAlwaysAccept:General")
EndFunction

Function AcceptCustomerOffer_Execute(Actor akActor, String contextJson, String paramsJson) Global
	skyrimnet_Brothel brothel = Brothel()
	If brothel
		brothel.AnswerDeal(akActor, True)
	EndIf
EndFunction

Function RefuseCustomerOffer_Execute(Actor akActor, String contextJson, String paramsJson) Global
	skyrimnet_Brothel brothel = Brothel()
	If brothel
		brothel.AnswerDeal(akActor, False)
	EndIf
EndFunction

Bool Function IsAwaitingAnswerFrom(Actor akActor)
	Return PendingSlotOf(akActor) >= 0
EndFunction

Function AnswerDeal(Actor akActor, Bool accepted)
	Int slot = PendingSlotOf(akActor)
	If slot < 0
		Return
	EndIf
	If accepted
		dealStates[slot] = DealAccepted
		PayForDeal(slot)
	Else
		dealStates[slot] = DealRefused
	EndIf
EndFunction

Int Function PendingSlotOf(Actor akActor)
	Int i = 0
	While akActor && i < DealSlots
		If dealStates[i] == DealPending && !dealSolicited[i] && dealWorkers[i] == akActor
			Return i
		EndIf
		i += 1
	EndWhile
	Return -1
EndFunction

Event OnSettingChange(String a_ID)
	If a_ID == "iServeKey:General" || a_ID == "iRegisterKey:General" || a_ID == "iPlayerServeKey:General"
		RegisterKeys()
	ElseIf a_ID == "iCustomerCount:General" || a_ID == "iCustomerSex:General" || a_ID == "iHiredWorkers:General" \
			|| a_ID == "iHiredSex:General"
		QueueAction("sync")
	ElseIf a_ID == "bAutoServe:General" || a_ID == "iAutoInterval:General"
		(GetAlias(0) as skyrimnet_BrothelPlayer).ScheduleAutoServe()
	ElseIf a_ID == "bVisitors:General"
		ScheduleVisitors()
	ElseIf a_ID == "sOwnerPick:General"
		PickOwner(OwnerPickIndex())
	ElseIf a_ID == "iOwnerInterval:General"
		ownerNextAt = Utility.GetCurrentRealTime() + OwnerIntervalSeconds()
		ScheduleNextUpdate()
	ElseIf a_ID == "bWorkerSolicit:General" || a_ID == "iSolicitInterval:General"
		solicitNextAt = Utility.GetCurrentRealTime() + SolicitIntervalSeconds()
		ScheduleNextUpdate()
	ElseIf a_ID == "bWorkerChat:General" || a_ID == "iChatInterval:General"
		chatNextAt = Utility.GetCurrentRealTime() + ChatIntervalSeconds()
		ScheduleNextUpdate()
	ElseIf a_ID == "bPlayerWorks:General" || a_ID == "bPlayerBuys:General"
		UpdateOwnerTalk()
	ElseIf a_ID == "bScoutDebtors:General"
		SyncDebtors()
		UpdateOwnerTalk()
	ElseIf a_ID == "bScoutAnyone:General"
		UpdateOwnerTalk()
	ElseIf a_ID == "iFramework:General"
		; The next scenes use the new framework; scenes starting or playing keep the one they began in.
		DetectFramework()
	ElseIf a_ID == "sWorkerPick:General" || a_ID == "iBrothelLevelGold:General" || a_ID == "iWorkerLevelGold:General"
		ShowLevels()
		RefreshMenu()
	EndIf
EndEvent

Function RegisterKeys()
	UnregisterForAllKeys()
	serveKey = GetModSettingInt("iServeKey:General")
	registerKey = GetModSettingInt("iRegisterKey:General")
	playerServeKey = GetModSettingInt("iPlayerServeKey:General")
	If serveKey > 0
		RegisterForKey(serveKey)
	EndIf
	If registerKey > 0
		RegisterForKey(registerKey)
	EndIf
	If playerServeKey > 0
		RegisterForKey(playerServeKey)
	EndIf
EndFunction

Event OnKeyDown(Int keyCode)
	If Utility.IsInMenuMode() || UI.IsTextInputEnabled()
		Return
	EndIf
	SwitchToPlayersBrothel()
	If keyCode == serveKey
		ServeCustomer(False)
	ElseIf keyCode == registerKey
		ToggleWorker(Game.GetCurrentCrosshairRef() as Actor)
	ElseIf keyCode == playerServeKey
		If PlayerWorks()
			ServePlayer()
		Else
			Debug.Notification("$SNB_PlayerNotWorking")
		EndIf
	EndIf
EndEvent

; MCM: whether the player works as one of the girls (own hotkey, the solicit topic, an NPC owner's
; rounds), and whether customers are also sent to the player: automatically, by hotkey, or on an NPC
; owner's recommendation.
Bool Function PlayerWorks()
	Return GetModSettingBool("bPlayerWorks:General")
EndFunction

Bool Function PlayerInAutoServe()
	Return PlayerWorks() && GetModSettingBool("bAutoIncludePlayer:General")
EndFunction

; The workers, then the player when the player works: index 0 to workerCount (inclusive); None for
; an empty place.
Actor Function StaffAt(Int index)
	If index < workerCount
		Return workers[index]
	ElseIf index == workerCount && PlayerWorks()
		Return Game.GetPlayer()
	EndIf
	Return None
EndFunction

; ---------------------------------------------------------------------------------------------
; MCM buttons and the watchdog
; ---------------------------------------------------------------------------------------------

Function DesignateBrothel()
	QueueAction("designate")
EndFunction

; MCM button: closes the brothel picked in the brothel list, once the menu closes.
Function ClearBrothel()
	QueueAction("clear", PickedBrothelSlot())
EndFunction

; Adds an action to the queue (one already waiting is not added twice; closing a brothel is, for
; each brothel picked) and books the update that runs it.
Function QueueAction(String work, Int slot = -1, Float delay = 0.1)
	If !pendingActions
		pendingActions = new String[16]
		pendingSlots = new Int[16]
		Int i = 0
		While i < pendingActions.Length
			pendingActions[i] = ""
			pendingSlots[i] = -1
			i += 1
		EndWhile
	EndIf
	Int at = pendingActions.Find(work)
	If at < 0 || (work == "clear" && pendingSlots[at] != slot)
		at = pendingActions.Find("")
		If at < 0
			Return
		EndIf
		pendingActions[at] = work
		pendingSlots[at] = slot
	EndIf
	RegisterForSingleUpdate(delay)
EndFunction

; Takes the oldest queued action off the queue ("" when there is none); its brothel slot, for
; closing one, goes to pendingSlot.
String Function NextAction()
	If !pendingActions || pendingActions[0] == ""
		Return ""
	EndIf
	String work = pendingActions[0]
	pendingSlot = pendingSlots[0]
	Int i = 1
	While i < pendingActions.Length
		pendingActions[i - 1] = pendingActions[i]
		pendingSlots[i - 1] = pendingSlots[i]
		i += 1
	EndWhile
	pendingActions[i - 1] = ""
	pendingSlots[i - 1] = -1
	Return work
EndFunction

Bool Function ActionsQueued()
	Return pendingActions && pendingActions[0] != ""
EndFunction

; Runs queued MCM actions, then clears deals that stalled. While any deal is open it comes back
; every WatchdogSeconds.
Event OnUpdate()
	; A topic's conversation is long: it runs below, after the next update is booked.
	String talk = ""
	String queued = NextAction()
	While queued != ""
		If queued == "designate"
			DoDesignateBrothel()
		ElseIf queued == "clear"
			CloseBrothel(pendingSlot)
		ElseIf queued == "sync"
			SyncCounts()
		ElseIf queued == "registerfollowers"
			DoRegisterFollowers()
		ElseIf queued == "unregisterfollowers"
			DoUnregisterFollowers()
		ElseIf queued == "manage"
			ManageMenu()
		ElseIf queued == "recommend" || queued == "buy" || queued == "solicit" || queued == "scout" || queued == "recruit"
			talk = queued
		EndIf
		queued = NextAction()
	EndWhile
	ClearStalledDeals()
	; The next update is booked before the long work below (a whole conversation and deal), so the
	; watchdog and the owner's rounds keep running meanwhile.
	Bool ownerDue = NpcOwnerDue()
	Bool solicitDue = SolicitDue()
	Bool chatDue = ChatDue()
	ScheduleNextUpdate()
	If talk == "recommend"
		Actor customer = pendingRecommend
		pendingRecommend = None
		PlayerRecommends(customer)
	ElseIf talk == "buy"
		Actor bought = pendingRecommend
		pendingRecommend = None
		PlayerBuys(bought)
		playerWantsTalk = False
	ElseIf talk == "solicit"
		Actor approached = pendingRecommend
		pendingRecommend = None
		PlayerSolicits(approached)
		; Set by the topic; PlayerSolicits may have returned before asking for the turn.
		playerWantsTalk = False
	ElseIf talk == "scout"
		Actor debtor = pendingRecommend
		pendingRecommend = None
		PlayerScouts(debtor)
		playerWantsTalk = False
	ElseIf talk == "recruit"
		Actor recruit = pendingRecommend
		pendingRecommend = None
		PlayerScouts(recruit, False)
		playerWantsTalk = False
	EndIf
	If ownerDue
		OwnerRound()
	EndIf
	If solicitDue
		WorkerSolicitRound()
	EndIf
	If chatDue
		WorkerChatRound()
	EndIf
EndEvent

; A queued MCM action already has a short update pending; the watchdog runs after it anyway.
Function ScheduleWatchdog()
	If !ActionsQueued()
		ScheduleNextUpdate()
	EndIf
EndFunction

; One update serves the watchdog (every WatchdogSeconds while a deal is open) and an NPC owner's
; rounds (at ownerNextAt), workers' invitations and their chats: it is booked for whichever comes first.
Function ScheduleNextUpdate()
	Float delay = 0.0
	If OpenDealCount() > 0
		delay = WatchdogSeconds
	EndIf
	If NpcOwnsBrothel()
		Float ownerDelay = ownerNextAt - Utility.GetCurrentRealTime()
		If ownerDelay < 1.0
			ownerDelay = 1.0
		EndIf
		If delay == 0.0 || ownerDelay < delay
			delay = ownerDelay
		EndIf
	EndIf
	If GetModSettingBool("bWorkerSolicit:General")
		Float solicitDelay = solicitNextAt - Utility.GetCurrentRealTime()
		If solicitDelay < 1.0
			solicitDelay = 1.0
		EndIf
		If delay == 0.0 || solicitDelay < delay
			delay = solicitDelay
		EndIf
	EndIf
	If GetModSettingBool("bWorkerChat:General")
		Float chatDelay = chatNextAt - Utility.GetCurrentRealTime()
		If chatDelay < 1.0
			chatDelay = 1.0
		EndIf
		If delay == 0.0 || chatDelay < delay
			delay = chatDelay
		EndIf
	EndIf
	If delay > 0.0
		RegisterForSingleUpdate(delay)
	EndIf
EndFunction

; 0 is allowed: then only townsfolk (and, with "Anyone can be a customer", other NPCs there) come.
Int Function TargetCustomerCount()
	Int count = GetModSettingInt("iCustomerCount:General")
	If count < 0
		Return 0
	ElseIf count > MaxCustomers
		Return MaxCustomers
	EndIf
	Return count
EndFunction

; How many of the brothel's own customers are women (MCM "Customers' sex": men, women, or half and
; half, with an odd count one more man: 3 is two men and a woman).
Int Function TargetWomenCount()
	Int sex = GetModSettingInt("iCustomerSex:General")
	If sex == 1
		Return TargetCustomerCount()
	ElseIf sex == 2
		Return TargetCustomerCount() / 2
	EndIf
	Return 0
EndFunction

Bool Function IsWoman(Actor akActor)
	Return akActor.GetLeveledActorBase().GetSex() == 1
EndFunction

; Pronouns for a customer in narrations, now that customers can be women.
String Function HeOf(Actor akActor)
	If IsWoman(akActor)
		Return "she"
	EndIf
	Return "he"
EndFunction

String Function HisOf(Actor akActor)
	If IsWoman(akActor)
		Return "her"
	EndIf
	Return "his"
EndFunction

String Function HimOf(Actor akActor)
	If IsWoman(akActor)
		Return "her"
	EndIf
	Return "him"
EndFunction

; A narration about a worker, who can be a man or a woman: {he}, {heC} (capitalised), {his} and {him}
; become that worker's pronouns.
String Function Gendered(String text, Actor who)
	text = ReplaceAll(text, "{he}", HeOf(who))
	If IsWoman(who)
		text = ReplaceAll(text, "{heC}", "She")
	Else
		text = ReplaceAll(text, "{heC}", "He")
	EndIf
	text = ReplaceAll(text, "{his}", HisOf(who))
	Return ReplaceAll(text, "{him}", HimOf(who))
EndFunction

String Function ReplaceAll(String text, String token, String value)
	Int tokenLength = StringUtil.GetLength(token)
	Int at = StringUtil.Find(text, token)
	While at >= 0
		String before = ""
		If at > 0
			before = StringUtil.Substring(text, 0, at)
		EndIf
		String after = ""
		If at + tokenLength < StringUtil.GetLength(text)
			after = StringUtil.Substring(text, at + tokenLength)
		EndIf
		text = before + value + after
		at = StringUtil.Find(text, token, at + StringUtil.GetLength(value))
	EndWhile
	Return text
EndFunction

; A man or a woman from the plugin's two customer NPCs, whose looks come from vanilla men's or
; women's templates.
Actor Function SpawnCustomer(ObjectReference near, Bool woman = False)
	Int baseID = CustomerBaseID
	If woman
		baseID = CustomerFemaleBaseID
	EndIf
	ActorBase customerBase = Game.GetFormFromFile(baseID, PluginName) as ActorBase
	Actor customer = near.PlaceAtMe(customerBase, 1, True, False) as Actor
	customer.MoveTo(near, Utility.RandomFloat(-200.0, 200.0), Utility.RandomFloat(-200.0, 200.0), 0.0)
	Return customer
EndFunction

; Saves from before the customer count setting hold a 3-slot array.
Function GrowCustomerSlots()
	If customers && customers.Length >= MaxCustomers
		Return
	EndIf
	Actor[] grown = new Actor[10]
	Int i = 0
	While customers && i < customers.Length
		grown[i] = customers[i]
		i += 1
	EndWhile
	customers = grown
EndFunction

; Brings the brothel to the MCM's customer count and sex mix. Dead or disabled customers are cleared
; away and replaced; one who has wandered out of the brothel is brought back. Extra men or women
; leave first, never one in a deal; then the missing ones appear inside the current brothel: beside
; the player there, else at the brothel's marker, else beside a customer there, else by the inside of
; its door. One kept for his deal leaves at the next sync.
Function SyncCustomers()
	If !brothelCell
		Return
	EndIf
	SyncCustomersLocked()
	RemoveStrayCustomersLocked()
EndFunction

; ---------------------------------------------------------------------------------------------
; The brothels' gate
; ---------------------------------------------------------------------------------------------

; Everything that changes which brothels there are, which one is current, or who their customers
; and hired workers are runs one at a time, behind this gate: switching to the brothel the player
; walked into, adding one, closing one, and bringing the customers and hired workers to the MCM's
; counts. These are asked for from several threads at once (location changes, the player alias's
; timer, hotkeys, loads, the MCM's queue, the Manage Brothel menu), and each takes many frames
; (placing and deleting NPCs). Before 0.4.7 two could run together: two switches each filled the
; same empty places with customers and saved the brothels' lists across each other, which left
; customers no brothel kept track of.
;
; Rules: the public functions (SwitchToPlayersBrothel, DoDesignateBrothel, CloseBrothel, SyncCounts,
; RemoveStrayCustomers) enter the gate, do the work in their ...Locked function and leave it. A
; ...Locked function, SyncCustomers, SyncHiredWorkers, BrothelChanged, SaveSlot and LoadSlot are
; only ever called inside the gate and never call a public one (the gate is not re-entrant).
Bool gateBusy
Float gateSince
; A gate held longer than this is a leftover (the game was closed mid-way) and is taken over.
Float Property GateStaleSeconds = 120.0 AutoReadOnly

; Waits for the gate and takes it. Nothing is dropped: a caller waits its turn.
Function EnterGate()
	Float now = Utility.GetCurrentRealTime()
	While gateBusy && now >= gateSince && now - gateSince < GateStaleSeconds
		Utility.Wait(0.25)
		now = Utility.GetCurrentRealTime()
	EndWhile
	gateBusy = True
	gateSince = now
EndFunction

Function LeaveGate()
	gateBusy = False
EndFunction

; False while a brothel is being switched to, added, closed or filled. Work that reads the current
; brothel but does not change the brothels (a new deal, the visitors' tick) skips its turn then
; instead of waiting: it comes round again.
Bool Function GateOpen()
	Float now = Utility.GetCurrentRealTime()
	Return !gateBusy || now < gateSince || now - gateSince >= GateStaleSeconds
EndFunction

; The MCM's counts changed (or may have): customers and hired workers of the current brothel.
Function SyncCounts()
	EnterGate()
	SyncCustomers()
	SyncHiredWorkers()
	LeaveGate()
EndFunction

; Removes the brothel's customer NPCs near the player that no brothel keeps track of (left by the
; double sync before 0.4.7, or by a brothel closed while they were away): not one of the current
; brothel's, not stored for another brothel, not in a deal or a scene.
Function RemoveStrayCustomers()
	EnterGate()
	RemoveStrayCustomersLocked()
	LeaveGate()
EndFunction

Function RemoveStrayCustomersLocked()
	Actor player = Game.GetPlayer()
	ActorBase manBase = Game.GetFormFromFile(CustomerBaseID, PluginName) as ActorBase
	ActorBase womanBase = Game.GetFormFromFile(CustomerFemaleBaseID, PluginName) as ActorBase
	ObjectReference[] found = PO3_SKSEFunctions.FindAllReferencesOfFormType(player, FormTypeNPC, 8000.0)
	Int removed = 0
	Int i = 0
	While i < found.Length
		Actor one = found[i] as Actor
		If one && !one.IsDisabled() && customers.Find(one) < 0
			ActorBase base = one.GetActorBase()
			If (base == manBase || base == womanBase) && !IsInDeal(one) && !InScene(one)
				Bool kept = False
				Int b = 0
				While b < BrothelSlots && !kept
					If brothelCells[b] && b != currentSlot && StorageUtil.FormListHas(brothelCells[b], "SNB_Customers", one)
						kept = True
					EndIf
					b += 1
				EndWhile
				If !kept
					one.Disable()
					one.Delete()
					removed += 1
				EndIf
			EndIf
		EndIf
		i += 1
	EndWhile
	If removed > 0 && GetModSettingBool("bDebugLog:General")
		DebugLog("Customers: " + removed + " stray customers removed")
	EndIf
EndFunction

Function SyncCustomersLocked()
	Actor player = Game.GetPlayer()
	Int men = 0
	Int women = 0
	Int cleared = 0
	Int brought = 0
	Int spawned = 0
	; Only somewhere inside the current brothel: the player there, the brothel's marker, a customer
	; there, or the inside of its door. Without any of them nobody appears or is brought back.
	ObjectReference anchor = None
	If player.GetParentCell() == brothelCell
		anchor = player
	ElseIf brothelMarker && brothelMarker.GetParentCell() == brothelCell
		anchor = brothelMarker
	EndIf
	Int i = 0
	While i < customers.Length
		Actor one = customers[i]
		If one && (one.IsDead() || one.IsDisabled() || IsBanned(one)) && !IsInDeal(one)
			one.Disable()
			one.Delete()
			customers[i] = None
			cleared += 1
		ElseIf one
			If !anchor && one.GetParentCell() == brothelCell
				anchor = one
			EndIf
		EndIf
		i += 1
	EndWhile
	If !anchor && insideDoor && insideDoor.GetParentCell() == brothelCell
		anchor = insideDoor
	EndIf
	i = 0
	While i < customers.Length
		Actor one = customers[i]
		If one
			If anchor && one.GetParentCell() != brothelCell && !IsInDeal(one)
				one.MoveTo(anchor, Utility.RandomFloat(-200.0, 200.0), Utility.RandomFloat(-200.0, 200.0), 0.0)
				brought += 1
			EndIf
			If IsWoman(one)
				women += 1
			Else
				men += 1
			EndIf
		EndIf
		i += 1
	EndWhile

	Int targetWomen = TargetWomenCount()
	Int targetMen = TargetCustomerCount() - targetWomen
	i = customers.Length - 1
	While i >= 0
		If customers[i] && !IsInDeal(customers[i])
			Bool woman = IsWoman(customers[i])
			If (woman && women > targetWomen) || (!woman && men > targetMen)
				customers[i].Disable()
				customers[i].Delete()
				customers[i] = None
				If woman
					women -= 1
				Else
					men -= 1
				EndIf
			EndIf
		EndIf
		i -= 1
	EndWhile
	i = 0
	While (men < targetMen || women < targetWomen) && anchor && i < customers.Length
		If !customers[i]
			Bool spawnWoman = women < targetWomen
			customers[i] = SpawnCustomer(anchor, spawnWoman)
			spawned += 1
			If spawnWoman
				women += 1
			Else
				men += 1
			EndIf
		EndIf
		i += 1
	EndWhile
	If GetModSettingBool("bDebugLog:General")
		String anchorName = "none"
		If anchor == player
			anchorName = "the player"
		ElseIf anchor == brothelMarker
			anchorName = "the brothel marker"
		ElseIf anchor == insideDoor
			anchorName = "the brothel door"
		ElseIf anchor
			anchorName = (anchor as Actor).GetDisplayName()
		EndIf
		DebugLog("Customers: " + men + " men and " + women + " women (want " + targetMen + " and " + targetWomen + ", " + customers.Length 			+ " places), " + spawned + " new, " + cleared + " cleared away, " + brought + " brought back, beside " + anchorName)
	EndIf
EndFunction

Function DismissCustomers()
	Int i = 0
	While i < customers.Length
		If customers[i]
			customers[i].Disable()
			customers[i].Delete()
			customers[i] = None
		EndIf
		i += 1
	EndWhile
EndFunction

; ---------------------------------------------------------------------------------------------
; Hired workers
; ---------------------------------------------------------------------------------------------

; With "Hired workers" above 0 (MCM), the brothel hires women of its own: they appear like the
; customers, are registered as workers on the spot at "Hired workers' level", and stay in the
; brothel. One who is unregistered leaves the game, and all leave when the brothel closes or
; moves; their levels go with them.

Int Property MaxHiredWorkers = 10 AutoReadOnly
Int Property WorkerBaseID = 0x826 AutoReadOnly
Int Property WorkerMaleBaseID = 0x829 AutoReadOnly

Bool Function IsHiredWorker(Actor akActor)
	If !akActor
		Return False
	EndIf
	ActorBase base = akActor.GetActorBase()
	Return base == Game.GetFormFromFile(WorkerBaseID, PluginName) as ActorBase \
		|| base == Game.GetFormFromFile(WorkerMaleBaseID, PluginName) as ActorBase
EndFunction

; How many of the hired workers are women (MCM "Hired workers' sex": women, men, or both; with
; both, an odd count has one more woman).
Int Function TargetHiredWomen()
	Int sex = GetModSettingInt("iHiredSex:General")
	If sex == 1
		Return 0
	ElseIf sex == 2
		Return (TargetHiredCount() + 1) / 2
	EndIf
	Return TargetHiredCount()
EndFunction

Int Function TargetHiredCount()
	Int count = GetModSettingInt("iHiredWorkers:General")
	If count < 0
		Return 0
	ElseIf count > MaxHiredWorkers
		Return MaxHiredWorkers
	EndIf
	Return count
EndFunction

; A new worker beside near, a woman or a man, registered at the MCM's starting level.
Function HireWorker(ObjectReference near, Bool woman = True)
	Int baseID = WorkerBaseID
	If !woman
		baseID = WorkerMaleBaseID
	EndIf
	ActorBase workerBase = Game.GetFormFromFile(baseID, PluginName) as ActorBase
	Actor worker = near.PlaceAtMe(workerBase, 1, True, False) as Actor
	worker.MoveTo(near, Utility.RandomFloat(-200.0, 200.0), Utility.RandomFloat(-200.0, 200.0), 0.0)
	Int level = GetModSettingInt("iHiredLevel:General")
	If level < 1
		level = 1
	ElseIf level > MaxLevel
		level = MaxLevel
	EndIf
	StorageUtil.SetIntValue(worker, "SNB_Gross", (level - 1) * WorkerLevelStep())
	StorageUtil.SetIntValue(worker, "SNB_HiredSlot", currentSlot)
	RegisterWorker(worker)
EndFunction

; Brings the current brothel's hired workers to the MCM's count and sex mix, as SyncCustomers does
; for customers: dead ones are cleared away and replaced, extra women or men leave (never one with a
; customer), missing ones appear beside the player in the brothel or beside a customer there.
Function SyncHiredWorkers()
	If !brothelCell
		Return
	EndIf
	Int women = 0
	Int men = 0
	Int i = workerCount - 1
	While i >= 0
		If IsHiredWorker(workers[i]) && HiredSlotOf(workers[i]) == currentSlot
			If workers[i].IsDead()
				RemoveWorkerAt(i)
			ElseIf IsWoman(workers[i])
				women += 1
			Else
				men += 1
			EndIf
		EndIf
		i -= 1
	EndWhile
	Int targetWomen = TargetHiredWomen()
	Int targetMen = TargetHiredCount() - targetWomen
	i = workerCount - 1
	While (women > targetWomen || men > targetMen) && i >= 0
		If IsHiredWorker(workers[i]) && HiredSlotOf(workers[i]) == currentSlot && !IsInDeal(workers[i])
			If IsWoman(workers[i])
				If women > targetWomen
					RemoveWorkerAt(i)
					women -= 1
				EndIf
			ElseIf men > targetMen
				RemoveWorkerAt(i)
				men -= 1
			EndIf
		EndIf
		i -= 1
	EndWhile
	ObjectReference anchor = None
	If Game.GetPlayer().GetParentCell() == brothelCell
		anchor = Game.GetPlayer()
	EndIf
	i = 0
	While !anchor && i < customers.Length
		If customers[i] && customers[i].GetParentCell() == brothelCell
			anchor = customers[i]
		EndIf
		i += 1
	EndWhile
	While women < targetWomen && anchor && workerCount < MaxWorkers
		HireWorker(anchor, True)
		women += 1
	EndWhile
	While men < targetMen && anchor && workerCount < MaxWorkers
		HireWorker(anchor, False)
		men += 1
	EndWhile
	ShowWorkerCount()
EndFunction

; The hired workers of the brothel in this slot (see Brothels below).
Function DismissHiredWorkers(Int slot)
	Int i = workerCount - 1
	While i >= 0
		If IsHiredWorker(workers[i]) && HiredSlotOf(workers[i]) == slot
			RemoveWorkerAt(i)
		EndIf
		i -= 1
	EndWhile
	ShowWorkerCount()
EndFunction

; Which brothel a hired worker works for. Those hired before there were several brothels have none
; stored and belong to the first.
Int Function HiredSlotOf(Actor worker)
	Return StorageUtil.GetIntValue(worker, "SNB_HiredSlot", 0)
EndFunction

; ---------------------------------------------------------------------------------------------
; Brothels
; ---------------------------------------------------------------------------------------------

; The player can run up to MaxUserBrothels brothels; BrothelSlots keeps one more slot, the last,
; for a quest to come. The rest of the script works on one brothel, the current one: brothelCell,
; customers, the town's people and its door and waiting spot, the owner and the brothel's takings.
; The current brothel is the one the player is in, or was in last. The others keep that state in
; StorageUtil on their cell, and it is swapped in when the player walks into one (or, closing one,
; it is cleared). Deals in flight and visitors on their way belong to the brothel left behind, so a
; switch closes the deals (gold given back before a scene) and sends the visitors home.
; Registered workers are shared: a worker takes customers in whichever brothel she is in. Hired
; workers belong to the brothel that hired them. MCM settings are shared by all brothels.

Int Property BrothelSlots = 11 AutoReadOnly
Int Property MaxUserBrothels = 10 AutoReadOnly

Cell[] brothelCells
Int currentSlot = -1
Bool brothelGrossSynced
; The MCM's brothel list as last shown, and the slot of each entry.
String[] brothelMenuNames
Int[] brothelMenuSlots

; Saves from before several brothels: their one brothel becomes the first. Saves from 0.2.0 to 0.4.7
; hold 4 slots (3 brothels and the one kept for later): their brothels keep their slot numbers, which
; the hired workers' SNB_HiredSlot and currentSlot refer to; the kept slot was never used.
Function GrowBrothelSlots()
	If brothelCells && brothelCells.Length >= BrothelSlots
		Return
	EndIf
	Cell[] grown = new Cell[11]
	If brothelCells
		Int i = 0
		While i < brothelCells.Length && i < grown.Length
			grown[i] = brothelCells[i]
			i += 1
		EndWhile
		brothelCells = grown
		Return
	EndIf
	brothelCells = grown
	currentSlot = -1
	If brothelCell
		brothelCells[0] = brothelCell
		currentSlot = 0
	EndIf
EndFunction

; How many brothels the player has made.
Int Function BrothelCount()
	Int count = 0
	Int i = 0
	While i < MaxUserBrothels
		If brothelCells[i]
			count += 1
		EndIf
		i += 1
	EndWhile
	Return count
EndFunction

; Closes every open deal: before a scene the customer gets the gold back (ReleaseDeal).
Function ReleaseOpenDeals()
	Int i = 0
	While i < DealSlots
		If dealStates[i] != DealFree
			ReleaseDeal(i)
		EndIf
		i += 1
	EndWhile
EndFunction

; Stores the current brothel's state on its cell.
Function SaveSlot()
	If !brothelCell
		Return
	EndIf
	Form slotKey = brothelCell
	StorageUtil.FormListClear(slotKey, "SNB_Customers")
	Int i = 0
	While i < customers.Length
		If customers[i]
			StorageUtil.FormListAdd(slotKey, "SNB_Customers", customers[i])
		EndIf
		i += 1
	EndWhile
	StorageUtil.FormListClear(slotKey, "SNB_TownPool")
	StorageUtil.FloatListClear(slotKey, "SNB_TownPoolLastVisit")
	i = 0
	While i < townPool.Length
		If townPool[i]
			StorageUtil.FormListAdd(slotKey, "SNB_TownPool", townPool[i])
			StorageUtil.FloatListAdd(slotKey, "SNB_TownPoolLastVisit", townPoolLastVisit[i])
		EndIf
		i += 1
	EndWhile
	StorageUtil.SetFormValue(slotKey, "SNB_Marker", brothelMarker)
	StorageUtil.SetFormValue(slotKey, "SNB_InsideDoor", insideDoor)
	StorageUtil.SetFormValue(slotKey, "SNB_OutsideDoor", outsideDoor)
	StorageUtil.SetFormValue(slotKey, "SNB_Owner", brothelOwner)
	StorageUtil.SetIntValue(slotKey, "SNB_BrothelGross", brothelGross)
EndFunction

; Makes the brothel in this slot the current one, reading its state from its cell. A slot never
; saved (a new brothel) starts empty.
Function LoadSlot(Int slot)
	currentSlot = slot
	brothelCell = None
	If slot >= 0
		brothelCell = brothelCells[slot]
	EndIf
	customers = new Actor[10]
	townPool = new Actor[40]
	townPoolLastVisit = new Float[40]
	brothelMarker = None
	insideDoor = None
	outsideDoor = None
	brothelOwner = None
	brothelGross = 0
	ownerKeptWaiting = None
	ownerLastReport = ""
	If !brothelCell
		Return
	EndIf
	Form slotKey = brothelCell
	Form[] stored = StorageUtil.FormListToArray(slotKey, "SNB_Customers")
	Int i = 0
	While i < stored.Length && i < customers.Length
		customers[i] = stored[i] as Actor
		i += 1
	EndWhile
	stored = StorageUtil.FormListToArray(slotKey, "SNB_TownPool")
	Float[] lastVisits = StorageUtil.FloatListToArray(slotKey, "SNB_TownPoolLastVisit")
	i = 0
	While i < stored.Length && i < townPool.Length
		townPool[i] = stored[i] as Actor
		If i < lastVisits.Length
			townPoolLastVisit[i] = lastVisits[i]
		EndIf
		i += 1
	EndWhile
	brothelMarker = StorageUtil.GetFormValue(slotKey, "SNB_Marker") as ObjectReference
	insideDoor = StorageUtil.GetFormValue(slotKey, "SNB_InsideDoor") as ObjectReference
	outsideDoor = StorageUtil.GetFormValue(slotKey, "SNB_OutsideDoor") as ObjectReference
	brothelOwner = StorageUtil.GetFormValue(slotKey, "SNB_Owner") as Actor
	brothelGross = StorageUtil.GetIntValue(slotKey, "SNB_BrothelGross", 0)
	If brothelOwner && brothelOwner.IsDead()
		brothelOwner = None
	EndIf
EndFunction

Function ClearSlotStorage(Cell slotCell)
	Form slotKey = slotCell
	StorageUtil.FormListClear(slotKey, "SNB_Customers")
	StorageUtil.FormListClear(slotKey, "SNB_TownPool")
	StorageUtil.FloatListClear(slotKey, "SNB_TownPoolLastVisit")
	StorageUtil.UnsetFormValue(slotKey, "SNB_Marker")
	StorageUtil.UnsetFormValue(slotKey, "SNB_InsideDoor")
	StorageUtil.UnsetFormValue(slotKey, "SNB_OutsideDoor")
	StorageUtil.UnsetFormValue(slotKey, "SNB_Owner")
	StorageUtil.UnsetIntValue(slotKey, "SNB_BrothelGross")
EndFunction

; Called when the player may have walked into another brothel (location changes, the player
; alias's timer, hotkeys, loads). Asked often and from several threads: the cell is looked at again
; once inside the gate, as another caller may have made the switch meanwhile.
Function SwitchToPlayersBrothel()
	If PlayersOtherBrothel() < 0
		Return
	EndIf
	EnterGate()
	Int slot = PlayersOtherBrothel()
	If slot >= 0
		SwitchToSlotLocked(slot)
	EndIf
	LeaveGate()
EndFunction

; The slot of the brothel the player is in when it is not the current one, else -1.
Int Function PlayersOtherBrothel()
	If !brothelCells
		Return -1
	EndIf
	Cell here = Game.GetPlayer().GetParentCell()
	If !here || here == brothelCell
		Return -1
	EndIf
	Return brothelCells.Find(here)
EndFunction

Function SwitchToSlotLocked(Int slot)
	If slot == currentSlot
		Return
	EndIf
	ReleaseOpenDeals()
	ReleaseAllVisitors()
	SaveSlot()
	LoadSlot(slot)
	BrothelChanged()
	If GetModSettingBool("bDebugLog:General") && brothelCell
		DebugLog("Brothel: now in " + brothelCell.GetName() + " (slot " + slot + ")")
	EndIf
EndFunction

; Brings the MCM, the topics and the timers in line with the current brothel, and its customers
; and hired workers up to the MCM's counts.
Function BrothelChanged()
	If brothelCell
		SyncCustomers()
		SyncHiredWorkers()
	EndIf
	ShowBrothelName()
	ShowBrothelCount()
	ShowOwner()
	ShowLevels()
	ShowWorkerCount()
	UpdateOwnerTalk()
	ScheduleVisitors()
	ShowVisitorStatus()
	ScheduleNextUpdate()
	(GetAlias(0) as skyrimnet_BrothelPlayer).ScheduleTick()
EndFunction

; The MCM's setting store is shared by every save, so the name is written again each time the menu
; opens: after a load it would still show the brothel of whichever save last changed it.
Function ShowBrothelName()
	If brothelCell
		SetModSettingString("sBrothelName:General", brothelCell.GetName())
	Else
		SetModSettingString("sBrothelName:General", "$SNB_None")
	EndIf
EndFunction

Function ShowBrothelCount()
	SetModSettingString("sBrothelCount:General", BrothelCount() + " / " + MaxUserBrothels)
EndFunction

; The MCM's brothel list: "1: Riften Bunkhouse" and so on; the pick is kept while it is still there,
; else the current brothel is picked. Set from OnPageSelect only (see OnConfigOpen).
Function RefreshBrothelMenu()
	brothelMenuNames = Utility.CreateStringArray(MaxUserBrothels)
	brothelMenuSlots = Utility.CreateIntArray(MaxUserBrothels)
	Int count = 0
	Int i = 0
	While i < MaxUserBrothels
		If brothelCells[i]
			brothelMenuNames[count] = (i + 1) + ": " + brothelCells[i].GetName()
			brothelMenuSlots[count] = i
			count += 1
		EndIf
		i += 1
	EndWhile
	If count == 0
		brothelMenuNames = new String[1]
		brothelMenuNames[0] = "$SNB_None"
		brothelMenuSlots = new Int[1]
		brothelMenuSlots[0] = -1
	Else
		brothelMenuNames = Utility.ResizeStringArray(brothelMenuNames, count)
		brothelMenuSlots = Utility.ResizeIntArray(brothelMenuSlots, count)
	EndIf
	SetMenuOptions("sBrothelPick:General", brothelMenuNames, brothelMenuNames)
	If brothelMenuNames.Find(GetModSettingString("sBrothelPick:General")) < 0
		Int current = brothelMenuSlots.Find(currentSlot)
		If current < 0
			current = 0
		EndIf
		SetModSettingString("sBrothelPick:General", brothelMenuNames[current])
	EndIf
EndFunction

; The slot picked in the MCM's brothel list; the current brothel when the list has not been shown.
Int Function PickedBrothelSlot()
	If brothelMenuNames
		Int index = brothelMenuNames.Find(GetModSettingString("sBrothelPick:General"))
		If index >= 0
			Return brothelMenuSlots[index]
		EndIf
	EndIf
	Return currentSlot
EndFunction

; Makes the interior the player stands in a new brothel, or makes it the current one if it already
; is one. The other brothels stay as they are.
Function DoDesignateBrothel()
	EnterGate()
	DesignateBrothelLocked()
	LeaveGate()
EndFunction

Function DesignateBrothelLocked()
	Actor player = Game.GetPlayer()
	Cell here = player.GetParentCell()
	If !here || !here.IsInterior()
		Debug.Notification("$SNB_NotInterior")
		Return
	EndIf
	Int existing = brothelCells.Find(here)
	If existing >= 0
		SwitchToSlotLocked(existing)
		Debug.Notification("$SNB_AlreadyBrothel")
		Return
	EndIf
	Int slot = brothelCells.Find(None)
	If slot < 0 || slot >= MaxUserBrothels
		Debug.Notification("$SNB_BrothelLimit")
		Return
	EndIf
	ReleaseOpenDeals()
	ReleaseAllVisitors()
	SaveSlot()
	brothelCells[slot] = here
	ClearSlotStorage(here)
	LoadSlot(slot)
	FindBrothelDoors()
	; The customers move in here: SyncCustomers fills the new brothel beside the player.
	BrothelChanged()
	Debug.Notification("$SNB_Designated")
EndFunction

; Closes the brothel in this slot: its customers and hired workers leave, its town and owner are
; forgotten. Closing the current one makes another brothel (if any) the current one.
Function CloseBrothel(Int slot)
	EnterGate()
	CloseBrothelLocked(slot)
	LeaveGate()
EndFunction

Function CloseBrothelLocked(Int slot)
	If slot < 0 || slot >= BrothelSlots || !brothelCells[slot]
		Return
	EndIf
	If slot == currentSlot
		ReleaseOpenDeals()
		DismissCustomers()
		ReleaseAllVisitors()
		ResetTown()
	Else
		Form slotKey = brothelCells[slot]
		Form[] stored = StorageUtil.FormListToArray(slotKey, "SNB_Customers")
		Int i = 0
		While i < stored.Length
			ObjectReference leaving = stored[i] as ObjectReference
			If leaving
				leaving.Disable()
				leaving.Delete()
			EndIf
			i += 1
		EndWhile
		ObjectReference marker = StorageUtil.GetFormValue(slotKey, "SNB_Marker") as ObjectReference
		If marker
			marker.Disable()
			marker.Delete()
		EndIf
	EndIf
	DismissHiredWorkers(slot)
	ClearSlotStorage(brothelCells[slot])
	brothelCells[slot] = None
	If slot == currentSlot
		Int next = 0
		While next < BrothelSlots && !brothelCells[next]
			next += 1
		EndWhile
		If next >= BrothelSlots
			next = -1
		EndIf
		LoadSlot(next)
	EndIf
	BrothelChanged()
	If !brothelCell
		; No brothel left to sync: customers nobody kept track of go too.
		RemoveStrayCustomersLocked()
	EndIf
	Debug.Notification("$SNB_Cleared")
EndFunction

; ---------------------------------------------------------------------------------------------
; Townsfolk visitors
; ---------------------------------------------------------------------------------------------

; With "Townsfolk visit" on (MCM), adults of the brothel's town walk over during the opening hours,
; wait there and are customers like the brothel's own; once served, or when they have waited too
; long or the brothel closes, they go back to their day. The mod learns who lives in town by
; looking around while the player is near the brothel's front door outside (ScanTown).

Int Property MaxVisitors = 5 AutoReadOnly
Int Property TownPoolSize = 40 AutoReadOnly
; How close to the brothel's front door (outside) the player must be for the people around to count
; as the town's, and how far around the player they are looked for.
Float Property TownRadius = 8000.0 AutoReadOnly
Float Property TownScanRadius = 6000.0 AutoReadOnly
; The engine's form type numbers for doors and NPCs, for po3's FindAllReferencesOfFormType.
Int Property FormTypeDoor = 29 AutoReadOnly
Int Property FormTypeNPC = 43 AutoReadOnly
; In game hours: how often visits are looked after, how long a visitor may take to arrive, and in
; game days how soon the same person may come again.
Float Property VisitorTickHours = 0.25 AutoReadOnly
Float Property VisitorWalkHours = 1.5 AutoReadOnly
Float Property VisitCooldownDays = 1.0 AutoReadOnly
; A visitor this close to the front door outside is let in: the door may be locked to them.
Float Property DoorReachDistance = 400.0 AutoReadOnly
Int Property VisitorWalking = 1 AutoReadOnly
Int Property VisitorInside = 2 AutoReadOnly

; Where visitors wait (placed where the player stands), the brothel's door to the outside and that
; door's other side.
ObjectReference brothelMarker
ObjectReference insideDoor
ObjectReference outsideDoor
Actor[] townPool
Float[] townPoolLastVisit
Actor[] visitors
Int[] visitorStates
Float[] visitorSince
Bool[] visitorServed

; Saves from before visitors have none of these arrays.
Function GrowVisitorSlots()
	If !townPool
		townPool = new Actor[40]
		townPoolLastVisit = new Float[40]
	EndIf
	If !visitors
		visitors = new Actor[5]
		visitorStates = new Int[5]
		visitorSince = new Float[5]
		visitorServed = new Bool[5]
	EndIf
EndFunction

Function ScheduleVisitors()
	UnregisterForUpdateGameTime()
	If GetModSettingBool("bVisitors:General")
		RegisterForSingleUpdateGameTime(VisitorTickHours)
	Else
		ReleaseAllVisitors()
		; Scouted workers are looked after on the same timer (on their way, or away from the brothels).
		If HasScouts()
			RegisterForSingleUpdateGameTime(VisitorTickHours)
		EndIf
	EndIf
EndFunction

Event OnUpdateGameTime()
	Bool visiting = GetModSettingBool("bVisitors:General")
	If visiting
		VisitorTick()
	EndIf
	ScoutTick()
	UpdateOwnerTalk()
	If visiting || HasScouts()
		RegisterForSingleUpdateGameTime(VisitorTickHours)
	EndIf
EndEvent

; Every VisitorTickHours: learns the town's people if the player is there, moves visitors along,
; and during the opening hours, now and then, sends one more on the way.
Function VisitorTick()
	If !GateOpen()
		Return
	EndIf
	If !brothelCell
		ReleaseAllVisitors()
		Return
	EndIf
	If Game.GetPlayer().GetParentCell() == brothelCell
		FindBrothelDoors()
	EndIf
	ScanTown()
	Float now = Utility.GetCurrentGameTime()
	Bool open = IsVisitingHour()
	Int count = 0
	Int i = 0
	While i < MaxVisitors
		If visitors[i]
			UpdateVisitor(i, now, open)
		EndIf
		If visitors[i]
			count += 1
		EndIf
		i += 1
	EndWhile
	If open && brothelMarker && count < MaxVisitorCount() && Utility.RandomInt(0, 1) == 0
		StartVisit(now)
	EndIf
	ShowVisitorStatus()
EndFunction

; Run while the player is in the brothel: places the waiting spot and finds the door to the outside
; (the one whose other side is in a worldspace).
Function FindBrothelDoors()
	Actor player = Game.GetPlayer()
	If !brothelMarker
		brothelMarker = player.PlaceAtMe(Game.GetForm(0x00003B), 1, True, False) ; XMarker
	EndIf
	If insideDoor && outsideDoor
		Return
	EndIf
	ObjectReference[] doors = PO3_SKSEFunctions.FindAllReferencesOfFormType(player, FormTypeDoor, 8192.0)
	Int i = 0
	While i < doors.Length
		ObjectReference destination = PO3_SKSEFunctions.GetDoorDestination(doors[i])
		If destination && doors[i].GetParentCell() == brothelCell && destination.GetWorldSpace()
			insideDoor = doors[i]
			outsideDoor = destination
			If GetModSettingBool("bDebugLog:General")
				DebugLog("Visitors: front door found, outside in " + destination.GetWorldSpace().GetName())
			EndIf
			Return
		EndIf
		i += 1
	EndWhile
EndFunction

; Forgets the waiting spot, the doors and the town's people: the brothel moved or closed.
Function ResetTown()
	If brothelMarker
		brothelMarker.Disable()
		brothelMarker.Delete()
		brothelMarker = None
	EndIf
	insideDoor = None
	outsideDoor = None
	townPool = new Actor[40]
	townPoolLastVisit = new Float[40]
EndFunction

; While the player is outside near the brothel's front door, the adults around are added to the
; town's people.
Function ScanTown()
	Actor player = Game.GetPlayer()
	If !outsideDoor || player.IsInInterior() || player.GetWorldSpace() != outsideDoor.GetWorldSpace() \
			|| player.GetDistance(outsideDoor) > TownRadius
		Return
	EndIf
	ObjectReference[] found = PO3_SKSEFunctions.FindAllReferencesOfFormType(player, FormTypeNPC, TownScanRadius)
	Int added = 0
	Int i = 0
	While i < found.Length
		Actor candidate = found[i] as Actor
		If CanVisit(candidate) && townPool.Find(candidate) < 0
			AddToTown(candidate)
			added += 1
		EndIf
		i += 1
	EndWhile
	If added > 0 && GetModSettingBool("bDebugLog:General")
		DebugLog("Visitors: " + added + " townsfolk learned, " + TownPoolCount() + " known")
	EndIf
EndFunction

; Into a free place in the list, or one whose person is gone; else over a random one.
Function AddToTown(Actor person)
	Int slot = townPool.Find(None)
	Int i = 0
	While slot < 0 && i < TownPoolSize
		If townPool[i].IsDead() || townPool[i].IsDisabled()
			slot = i
		EndIf
		i += 1
	EndWhile
	If slot < 0
		slot = Utility.RandomInt(0, TownPoolSize - 1)
	EndIf
	townPool[slot] = person
	townPoolLastVisit[slot] = 0.0
EndFunction

Int Function TownPoolCount()
	Int count = 0
	Int i = 0
	While i < TownPoolSize
		If townPool[i] && !townPool[i].IsDead()
			count += 1
		EndIf
		i += 1
	EndWhile
	Return count
EndFunction

; Who may ever visit: an adult person who is not the player, a guard, a follower, a registered
; worker, one of the brothel's own customers or hostile.
Bool Function CanVisit(Actor person)
	Actor player = Game.GetPlayer()
	Return person && person != player && !IsBanned(person) && !person.IsDead() && !person.IsDisabled() && !person.IsChild() \
		&& IsPerson(person) && !person.IsGuard() && !person.IsPlayerTeammate() \
		&& !person.IsInFaction(Game.GetFormFromFile(0x05C84E, "Skyrim.esm") as Faction) \
		&& workers.Find(person) < 0 && customers.Find(person) < 0 && person != brothelOwner && !person.IsHostileToActor(player) \
		&& person.GetActorBase() != Game.GetFormFromFile(CustomerBaseID, PluginName) as ActorBase \
		&& person.GetActorBase() != Game.GetFormFromFile(CustomerFemaleBaseID, PluginName) as ActorBase && !IsHiredWorker(person)
EndFunction

; Who may set off now: of the sex the MCM asks for, free (no fight, quest scene or talk with the
; player, no deal) and not here within the last VisitCooldownDays.
Bool Function ReadyToVisit(Int poolIndex, Float now)
	Actor person = townPool[poolIndex]
	If !CanVisit(person) || person.IsInCombat() || person.GetCurrentScene() || person.IsInDialogueWithPlayer() \
			|| visitors.Find(person) >= 0 || IsInDeal(person) || now - townPoolLastVisit[poolIndex] < VisitCooldownDays
		Return False
	EndIf
	Int wanted = GetModSettingInt("iVisitorSex:General") ; 0 men, 1 women, 2 both
	Return wanted == 2 || person.GetLeveledActorBase().GetSex() == wanted
EndFunction

; Sends one of the town's people, picked from a random start, to the waiting spot.
Function StartVisit(Float now)
	Int slot = visitors.Find(None)
	If slot < 0
		Return
	EndIf
	Int start = Utility.RandomInt(0, TownPoolSize - 1)
	Int i = 0
	While i < TownPoolSize
		Int index = (start + i) % TownPoolSize
		If ReadyToVisit(index, now)
			Actor visitor = townPool[index]
			visitors[slot] = visitor
			visitorStates[slot] = VisitorWalking
			visitorSince[slot] = now
			visitorServed[slot] = False
			townPoolLastVisit[index] = now
			PO3_SKSEFunctions.SetLinkedRef(visitor, brothelMarker, VisitLink())
			ActorUtil.AddPackageOverride(visitor, VisitTravelPackage(), 60)
			visitor.EvaluatePackage()
			If GetModSettingBool("bDebugLog:General")
				DebugLog("Visitors: " + visitor.GetDisplayName() + " sets off for the brothel")
			EndIf
			Return
		EndIf
		i += 1
	EndWhile
EndFunction

; Walking: inside the brothel (or at its door), the visitor starts waiting; one who takes too long
; is let in if the player is there to serve, else goes home. Waiting: once served, after the MCM's
; hours or when the brothel closes, the visitor goes home. One in a deal is left alone.
Function UpdateVisitor(Int slot, Float now, Bool open)
	Actor visitor = visitors[slot]
	If visitor.IsDead() || visitor.IsDisabled()
		ReleaseVisitor(slot)
		Return
	EndIf
	If IsInDeal(visitor)
		Return
	EndIf
	If visitorStates[slot] == VisitorWalking
		Bool atDoor = outsideDoor && visitor.GetWorldSpace() && visitor.GetWorldSpace() == outsideDoor.GetWorldSpace() \
			&& visitor.GetDistance(outsideDoor) < DoorReachDistance
		Bool playerHere = Game.GetPlayer().GetParentCell() == brothelCell
		If visitor.GetParentCell() == brothelCell
			EnterBrothel(slot, now)
		ElseIf !open
			ReleaseVisitor(slot)
		ElseIf insideDoor && (atDoor || (playerHere && now - visitorSince[slot] > VisitorWalkHours / 24.0))
			visitor.MoveTo(insideDoor)
			EnterBrothel(slot, now)
		ElseIf now - visitorSince[slot] > VisitorWalkHours / 24.0
			ReleaseVisitor(slot)
		EndIf
	ElseIf !open
		ReleaseVisitor(slot)
	ElseIf workers.Find(visitor) >= 0
		; Registered as a worker while visiting: no longer a customer, so not sent home once served
		; or after the visit's hours; the brothel's closing hours still end the day.
		Return
	ElseIf visitorServed[slot] || now - visitorSince[slot] > VisitStayHours() / 24.0
		ReleaseVisitor(slot)
	EndIf
EndFunction

Function EnterBrothel(Int slot, Float now)
	Actor visitor = visitors[slot]
	ActorUtil.RemovePackageOverride(visitor, VisitTravelPackage())
	ActorUtil.AddPackageOverride(visitor, VisitWaitPackage(), 60)
	visitor.EvaluatePackage()
	visitorStates[slot] = VisitorInside
	visitorSince[slot] = now
	If Game.GetPlayer().GetParentCell() == brothelCell
		Debug.Notification(Phrase("visitorBefore", "") + visitor.GetDisplayName() + Phrase("visitorAfter", " has come to the brothel."))
		CheckFamilyOnArrival(visitor)
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Visitors: " + visitor.GetDisplayName() + " is in the brothel")
	EndIf
EndFunction

; Back to the visitor's own day: the packages and the link to the waiting spot are taken off.
Function ReleaseVisitor(Int slot)
	Actor visitor = visitors[slot]
	visitors[slot] = None
	If !visitor
		Return
	EndIf
	ActorUtil.RemovePackageOverride(visitor, VisitTravelPackage())
	ActorUtil.RemovePackageOverride(visitor, VisitWaitPackage())
	PO3_SKSEFunctions.SetLinkedRef(visitor, None, VisitLink())
	visitor.EvaluatePackage()
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Visitors: " + visitor.GetDisplayName() + " goes home")
	EndIf
EndFunction

Function ReleaseAllVisitors()
	Int i = 0
	While visitors && i < MaxVisitors
		ReleaseVisitor(i)
		i += 1
	EndWhile
EndFunction

; Whether now is within the MCM's opening hours; opening and closing at the same hour is all day,
; and closing earlier than opening runs past midnight.
Bool Function IsVisitingHour()
	Float now = Utility.GetCurrentGameTime()
	Int hour = ((now - Math.Floor(now)) * 24.0) as Int
	Int opening = GetModSettingInt("iVisitStart:General")
	Int closing = GetModSettingInt("iVisitEnd:General")
	If opening == closing
		Return True
	ElseIf opening < closing
		Return hour >= opening && hour < closing
	EndIf
	Return hour >= opening || hour < closing
EndFunction

Int Function MaxVisitorCount()
	Int count = GetModSettingInt("iMaxVisitors:General")
	If count < 1
		Return 1
	ElseIf count > MaxVisitors
		Return MaxVisitors
	EndIf
	Return count
EndFunction

Float Function VisitStayHours()
	Int hours = GetModSettingInt("iVisitStay:General")
	If hours < 1
		hours = 1
	EndIf
	Return hours as Float
EndFunction

Function ShowVisitorStatus()
	SetModSettingString("sVisitorPool:General", TownPoolCount() as String)
EndFunction

Package Function VisitTravelPackage()
	Return Game.GetFormFromFile(0x0235E2, "Skyrim.esm") as Package ; defaultTravelToLinkCustom02
EndFunction

; Stands about near the waiting spot. Not a sandbox: that one lets visitors sleep in the beds.
Package Function VisitWaitPackage()
	Return Game.GetFormFromFile(0x0C22CF, "Skyrim.esm") as Package ; defaultHoldPositionLinkCustom02_512UntilReleased
EndFunction

Keyword Function VisitLink()
	Return Game.GetFormFromFile(0x05D5E7, "Skyrim.esm") as Keyword   ; LinkCustom02
EndFunction

; ---------------------------------------------------------------------------------------------
; The owner
; ---------------------------------------------------------------------------------------------

; The brothel's owner (MCM): the player, an NPC or nobody. The owner takes the MCM's share of every
; payment. A player owner can offer anyone in the brothel one of the workers in conversation (the
; skyrimnet_Brothel_RecommendTopic topic); an NPC owner, every so often, recommends a worker to a
; customer or talks to a worker about her takings.

Int Property WorkerFactionID = 0x804 AutoReadOnly
Int Property OwnerTalkID = 0x805 AutoReadOnly
Int Property RecommendTopicID = 0x807 AutoReadOnly
Int Property MaxOwnerCandidates = 30 AutoReadOnly
String Property ChoicesTagRecommend = "SNB_Recommend" AutoReadOnly
Int Property MaxRecommendChoices = 4 AutoReadOnly
; An NPC owner takes a worker without a customer for this many game hours to task; when every
; worker had one more recently, the owner praises the one who earned most instead.
Float Property SlowHours = 3.0 AutoReadOnly
; How close an NPC owner must be to whom they talk to.
Float Property OwnerTalkDistance = 1500.0 AutoReadOnly

Actor brothelOwner
; The MCM's owner list as last shown: index 0 is nobody, 1 the player.
Actor[] ownerCandidates
; Real time (this session) of an NPC owner's next round; set again on every load.
Float ownerNextAt
Actor pendingRecommend

Faction Function WorkerFaction()
	Return Game.GetFormFromFile(WorkerFactionID, PluginName) as Faction
EndFunction

Bool Function NpcOwnsBrothel()
	Return brothelOwner && brothelOwner != Game.GetPlayer()
EndFunction

; On every load: workers carry the worker faction (the owner's topic is not offered to them), the
; topic is on or off, and the MCM shows the owner.
Function SyncOwnerState()
	Faction workerMark = WorkerFaction()
	Int i = 0
	While i < workerCount
		If workers[i] && !workers[i].IsInFaction(workerMark)
			workers[i].AddToFaction(workerMark)
		EndIf
		i += 1
	EndWhile
	If brothelOwner && brothelOwner.IsDead()
		brothelOwner = None
	EndIf
	UpdateOwnerTalk()
	ShowOwner()
EndFunction

; The owner's topic shows only while the player owns the brothel and is in it. Its text comes from
; strings.json, which a translation replaces. Called on loads, owner changes, game-time ticks and
; when the player changes location (player alias).
; Once per load: the topic names as set, in the debug log.
Bool topicNamesLogged

Function UpdateOwnerTalk()
	Actor player = Game.GetPlayer()
	GlobalVariable onOff = Game.GetFormFromFile(OwnerTalkID, PluginName) as GlobalVariable
	If brothelOwner == player && brothelCell && player.GetParentCell() == brothelCell
		onOff.SetValue(1.0)
	Else
		onOff.SetValue(0.0)
	EndIf
	Game.GetFormFromFile(RecommendTopicID, PluginName).SetName(Phrase("recommendTopic", "(Introduce one of the workers)"))
	; The player's own topic as a worker: inviting this person.
	GlobalVariable solicitOnOff = Game.GetFormFromFile(PlayerSolicitTalkID, PluginName) as GlobalVariable
	If PlayerWorks() && brothelCell && player.GetParentCell() == brothelCell
		solicitOnOff.SetValue(1.0)
	Else
		solicitOnOff.SetValue(0.0)
	EndIf
	Game.GetFormFromFile(SolicitTopicID, PluginName).SetName(Phrase("solicitTopic", "(Offer your company)"))
	; The player's topic as a customer: buying this worker.
	GlobalVariable buyOnOff = Game.GetFormFromFile(PlayerBuyTalkID, PluginName) as GlobalVariable
	If BuyingAllowed() && brothelCell && player.GetParentCell() == brothelCell
		buyOnOff.SetValue(1.0)
	Else
		buyOnOff.SetValue(0.0)
	EndIf
	Game.GetFormFromFile(BuyTopicID, PluginName).SetName(Phrase("buyTopic", "(Buy their company)"))
	; Scouting a debtor (IOU Ledger), anywhere, while a brothel is set up.
	GlobalVariable scoutOnOff = Game.GetFormFromFile(PlayerScoutTalkID, PluginName) as GlobalVariable
	If ScoutingOn()
		scoutOnOff.SetValue(1.0)
	Else
		scoutOnOff.SetValue(0.0)
	EndIf
	Game.GetFormFromFile(ScoutTopicID, PluginName).SetName(Phrase("scoutTopic", "(Offer work at the brothel to pay off the debt)"))
	; Recruiting anyone who owes nothing, anywhere, while a brothel is set up.
	GlobalVariable recruitOnOff = Game.GetFormFromFile(PlayerRecruitTalkID, PluginName) as GlobalVariable
	If RecruitingOn()
		recruitOnOff.SetValue(1.0)
	Else
		recruitOnOff.SetValue(0.0)
	EndIf
	; Banning a customer: offered to anyone (not a worker) while the player has a brothel.
	GlobalVariable banOnOff = Game.GetFormFromFile(PlayerBanTalkID, PluginName) as GlobalVariable
	If brothelCells && BrothelCount() > 0
		banOnOff.SetValue(1.0)
	Else
		banOnOff.SetValue(0.0)
	EndIf
	Game.GetFormFromFile(BanTopicID, PluginName).SetName(Phrase("bantopic", "(Ban from the brothel)"))
	Game.GetFormFromFile(UnbanTopicID, PluginName).SetName(Phrase("unbantopic", "(Lift the ban from the brothel)"))
	Form recruitTopic = Game.GetFormFromFile(RecruitTopicID, PluginName)
	recruitTopic.SetName(Phrase("recruitTopic", "(Offer work at the brothel)"))
	If GetModSettingBool("bDebugLog:General") && !topicNamesLogged
		topicNamesLogged = True
		DebugLog("Topics: recruit '" + recruitTopic.GetName() + "', scout '" + Game.GetFormFromFile(ScoutTopicID, PluginName).GetName() 			+ "', buy '" + Game.GetFormFromFile(BuyTopicID, PluginName).GetName() + "', phrase '" + Phrase("recruitTopic", "<missing>") + "'")
	EndIf
EndFunction

Function ShowOwner()
	If brothelOwner
		SetModSettingString("sOwnerName:General", brothelOwner.GetDisplayName())
	Else
		SetModSettingString("sOwnerName:General", "$SNB_None")
	EndIf
EndFunction

; The MCM's owner list, refilled each time the menu opens: nobody, the player, the current owner,
; and the adults in the brothel right now (not its own customers or visitors).
Function RefreshOwnerMenu()
	Actor player = Game.GetPlayer()
	ownerCandidates = new Actor[30]
	ownerCandidates[1] = player
	Int count = 2
	If NpcOwnsBrothel()
		ownerCandidates[2] = brothelOwner
		count = 3
	EndIf
	If brothelCell && player.GetParentCell() == brothelCell
		Actor[] nearby = MiscUtil.ScanCellNPCs(player, 0.0, None, True)
		Int i = 0
		While i < nearby.Length && count < MaxOwnerCandidates
			Actor npc = nearby[i]
			If npc != player && ownerCandidates.Find(npc) < 0 && IsPerson(npc) && !npc.IsChild() && !npc.IsDisabled() \
					&& customers.Find(npc) < 0 && visitors.Find(npc) < 0 && !npc.IsHostileToActor(player)
				ownerCandidates[count] = npc
				count += 1
			EndIf
			i += 1
		EndWhile
	EndIf
	String[] names = Utility.CreateStringArray(count)
	names[0] = "$SNB_None"
	Int j = 1
	While j < count
		names[j] = ownerCandidates[j].GetDisplayName()
		j += 1
	EndWhile
	ownerMenuNames = names
	SetMenuOptions("sOwnerPick:General", names, names)
	Int current = 0
	If brothelOwner
		current = ownerCandidates.Find(brothelOwner)
	EndIf
	SetModSettingString("sOwnerPick:General", names[current])
	ShowOwner()
EndFunction

; The owner list as last shown in the MCM, in ownerCandidates' order.
String[] ownerMenuNames

; From the MCM's list (its change event, and again when the menu closes in case that event did not
; come). The "current owner" line is redrawn at once.
; redraw: from the menu's change event, where MCM Helper expects RefreshMenu; never while the menu
; is closing (OnConfigClose), when the page cache is being torn down.
Function PickOwner(Int index, Bool redraw = True)
	If index < 0
		Return
	EndIf
	Actor picked = None
	If ownerCandidates && index > 0 && index < ownerCandidates.Length
		picked = ownerCandidates[index]
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Owner pick " + index + ": " + picked + " (was " + brothelOwner + ")")
	EndIf
	If picked == brothelOwner
		Return
	EndIf
	brothelOwner = picked
	ownerNextAt = Utility.GetCurrentRealTime() + OwnerIntervalSeconds()
	SyncOwnerState()
	ScheduleNextUpdate()
	If redraw
		RefreshMenu()
	EndIf
EndFunction

Event OnConfigClose()
	PickOwner(OwnerPickIndex(), False)
EndEvent

; The owner list's pick, found by its text (MCM Helper keeps a menu's value as the option text);
; -1 when the list has not been shown.
Int Function OwnerPickIndex()
	If !ownerMenuNames
		Return -1
	EndIf
	Return ownerMenuNames.Find(GetModSettingString("sOwnerPick:General"))
EndFunction

; Each worker's takings, kept on her (PapyrusUtil StorageUtil): when she last had a customer (game
; days), how many she has had and the gold she kept.
Function RecordSale(Actor worker, Int amount)
	StorageUtil.SetFloatValue(worker, "SNB_LastServed", Utility.GetCurrentGameTime())
	StorageUtil.AdjustIntValue(worker, "SNB_Served", 1)
	StorageUtil.AdjustIntValue(worker, "SNB_Earned", amount)
	RepayFromSale(worker, amount)
	MaybeQuit(worker)
EndFunction

; The owner's topic was picked: the conversation runs once the dialogue menu has closed.
Function RecommendTopicChosen(Actor customer)
	pendingRecommend = customer
	QueueAction("recommend", -1, 0.5)
EndFunction

; The player, as owner, offers this person one of the free workers. Through the built-in Player Choices
; the player picks among lines that each recommend one worker; the person answers, then walks over
; to the worker picked and makes the usual offer.
Function PlayerRecommends(Actor customer)
	Actor player = Game.GetPlayer()
	If brothelOwner != player || !brothelCell || player.GetParentCell() != brothelCell
		Debug.Notification("$SNB_NotInBrothel")
		Return
	EndIf
	If !customer || IsInDeal(customer) || WorkerDealCount() >= MaxConcurrent()
		Debug.Notification("$SNB_Busy")
		Return
	EndIf
	Actor[] offered = new Actor[4]
	String[] intents = Utility.CreateStringArray(MaxRecommendChoices + 1)
	Int count = 0
	Int start = 0
	If workerCount > 0
		start = Utility.RandomInt(0, workerCount - 1)
	EndIf
	Int i = 0
	While i < workerCount && count < MaxRecommendChoices
		Actor worker = workers[(start + i) % workerCount]
		If worker && worker != customer && worker != player && !worker.IsDead() && worker.GetParentCell() == brothelCell \
				&& !IsInDeal(worker) && !InScene(worker) && IsFreeCustomer(customer, worker)
			offered[count] = worker
			intents[count] = "recommend " + worker.GetDisplayName() + " to " + customer.GetDisplayName() \
				+ " for tonight, saying what makes " + HimOf(worker) + " worth the money"
			count += 1
		EndIf
		i += 1
	EndWhile
	If count == 0
		Debug.Notification("$SNB_NoWorker")
		Return
	EndIf
	intents[count] = "say it was nothing after all"
	intents = Utility.ResizeStringArray(intents, count + 1)
	Int picked = 0
	If ChoicesReady()
		picked = AskPlayer(customer, "the brothel's owner offers " + customer.GetDisplayName() + " one of the workers", \
			player.GetDisplayName() + " runs this brothel. " + customer.GetDisplayName() + " is here, and " + player.GetDisplayName() \
			+ " walks up to " + customer.GetDisplayName() + " to offer one of the workers here tonight.", \
			intents, ChoicesTagRecommend, -1, True, True)
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Owner (player) recommends to " + customer.GetDisplayName() + ": pick " + picked + " of " + count)
	EndIf
	If picked >= 0 && picked < count
		ServePair(offered[picked], customer, False)
	EndIf
EndFunction

; Seconds between an NPC owner's rounds (MCM), at least 10.
Float Function OwnerIntervalSeconds()
	Int seconds = GetModSettingInt("iOwnerInterval:General")
	If seconds < 10
		seconds = 10
	EndIf
	Return seconds as Float
EndFunction

; Whether an NPC owner's round is due now (real time); books the next one either way, so a round
; that cannot be made now (the owner busy, the player out) waits a full interval.
Bool Function NpcOwnerDue()
	If !NpcOwnsBrothel() || Utility.GetCurrentRealTime() < ownerNextAt
		Return False
	EndIf
	ownerNextAt = Utility.GetCurrentRealTime() + OwnerIntervalSeconds()
	Return True
EndFunction

; An NPC owner's round: the owner, in the brothel with the player and free, either recommends a
; worker to a customer or talks to a worker.
Function OwnerRound()
	Actor owner = brothelOwner
	If !brothelCell || !owner || Game.GetPlayer().GetParentCell() != brothelCell || owner.GetParentCell() != brothelCell \
			|| owner.IsDead() || owner.IsInCombat() || IsInDeal(owner) || InScene(owner) || talking \
			|| Utility.IsInMenuMode()
		Return
	EndIf
	If Utility.RandomInt(0, 1) == 0 && OwnerRecommends()
		Return
	EndIf
	If OwnerTalksToWorker()
		Return
	EndIf
	; Every worker is with a customer (or there is none to talk to): the owner does not fall silent.
	OwnerWhileBusy()
EndFunction

; What the owner last said while no worker was free, so a short round interval does not repeat it:
; the customer last kept waiting (again only after OwnerRepeatSeconds), and the last report.
Actor ownerKeptWaiting
Float ownerKeptWaitingAt
String ownerLastReport
Float Property OwnerRepeatSeconds = 180.0 AutoReadOnly

; While no worker is free: the owner keeps a waiting customer in good spirits, naming the girls who
; are busy; with nobody waiting, tells the player how business is going. Says nothing when that
; would repeat what was just said: the same customer kept waiting, or the same report.
Function OwnerWhileBusy()
	Actor owner = brothelOwner
	Actor player = Game.GetPlayer()
	String o = owner.GetDisplayName()
	String busy = ""
	Int i = 0
	While i <= workerCount
		Actor worker = StaffAt(i)
		If worker && worker != owner && worker.GetParentCell() == brothelCell && (IsInDeal(worker) || InScene(worker))
			If busy != ""
				busy += ", "
			EndIf
			busy += worker.GetDisplayName()
		EndIf
		i += 1
	EndWhile
	Actor waiting = WaitingCustomerNear(owner)
	If waiting && waiting == ownerKeptWaiting && Utility.GetCurrentRealTime() - ownerKeptWaitingAt < OwnerRepeatSeconds
		Return
	EndIf
	If waiting
		ownerKeptWaiting = waiting
		ownerKeptWaitingAt = Utility.GetCurrentRealTime()
		String who = "all the workers are busy with customers right now"
		If busy != ""
			who = "the workers are busy with customers right now (" + busy + ")"
		EndIf
		OwnerSpeaks(o + " runs this brothel, and " + who + ". " + o + " walks over to " + waiting.GetDisplayName() \
			+ ", a customer who is waiting, keeps " + HimOf(waiting) + " in good spirits and asks " + HimOf(waiting) + " to wait a little longer, in a few lines.", waiting)
		If GetModSettingBool("bDebugLog:General")
			DebugLog("Owner " + o + " keeps " + waiting.GetDisplayName() + " waiting")
		EndIf
	ElseIf !IsInDeal(player) && !InScene(player) && owner.GetDistance(player) <= OwnerTalkDistance
		String report = BusinessReport()
		If report == ownerLastReport
			Return
		EndIf
		ownerLastReport = report
		OwnerSpeaks(o + " runs this brothel and tells " + player.GetDisplayName() + " how business is going: " + report \
			+ ". " + o + " says it in a few lines, in " + o + "'s own manner.", player)
		If GetModSettingBool("bDebugLog:General")
			DebugLog("Owner " + o + " reports to the player: " + report)
		EndIf
	EndIf
EndFunction

; The free customer (the brothel's own, or a visitor from town) nearest to the owner, within
; OwnerTalkDistance; None when there is none.
Actor Function WaitingCustomerNear(Actor owner)
	Actor nearest = None
	Float nearestDistance = 0.0
	Int i = 0
	While i < customers.Length + MaxVisitors
		Actor candidate = None
		If i < customers.Length
			candidate = customers[i]
		ElseIf visitorStates[i - customers.Length] == VisitorInside
			candidate = visitors[i - customers.Length]
		EndIf
		If candidate && candidate != owner && workers.Find(candidate) < 0 && !candidate.IsDead() && !candidate.IsDisabled() && candidate.Is3DLoaded() \
				&& candidate.GetParentCell() == brothelCell && !IsInDeal(candidate) && !InScene(candidate)
			Float distance = owner.GetDistance(candidate)
			If distance <= OwnerTalkDistance && (!nearest || distance < nearestDistance)
				nearest = candidate
				nearestDistance = distance
			EndIf
		EndIf
		i += 1
	EndWhile
	Return nearest
EndFunction

; The night's takings so far, from the workers' records and the house's: "the girls have served N
; customers and kept X gold, and the house has taken Y gold". A night paid for up front counts as
; soon as it is paid, as the house's share does: the workers' records only grow when its scene ends.
String Function BusinessReport()
	Int served = 0
	Int earned = 0
	Int i = 0
	While i <= workerCount
		Actor worker = StaffAt(i)
		If worker
			served += StorageUtil.GetIntValue(worker, "SNB_Served")
			earned += StorageUtil.GetIntValue(worker, "SNB_Earned")
		EndIf
		i += 1
	EndWhile
	i = 0
	While i < DealSlots
		If dealWorkers[i] && dealPaid[i] && dealWorkers[i] != brothelOwner
			served += 1
			earned += dealPaidWorker[i]
		EndIf
		i += 1
	EndWhile
	String report = "the workers have served " + served + " customers in all and kept " + earned + " gold"
	If brothelOwner
		report += ", and the house has taken " + StorageUtil.GetIntValue(brothelOwner, "SNB_HouseTake") + " gold"
	EndIf
	Return report
EndFunction

; The NPC owner walks over to a free customer and recommends a free worker by name; then the
; customer goes to her and makes the usual offer. False when there is no such pair.
Bool Function OwnerRecommends()
	If WorkerDealCount() >= MaxConcurrent()
		Return False
	EndIf
	Actor owner = brothelOwner
	Actor worker = PickWorker(PlayerInAutoServe())
	If !worker || worker == owner
		Return False
	EndIf
	Actor customer = PickCustomer(worker)
	If !customer || owner.GetDistance(customer) > OwnerTalkDistance
		Return False
	EndIf
	String o = owner.GetDisplayName()
	OwnerSpeaks(o + " runs this brothel. " + o + " walks over to " + customer.GetDisplayName() + ", a customer, and recommends " \
		+ worker.GetDisplayName() + ", one of the workers here tonight: " + o + Gendered(" names {him} and says what makes {him} worth the money, in a few lines.", worker), \
		customer)
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Owner " + o + " recommends " + worker.GetDisplayName() + " to " + customer.GetDisplayName())
	EndIf
	ServePair(worker, customer, True)
	Return True
EndFunction

; The NPC owner talks to a worker about her takings: the one who has gone longest without a
; customer is taken to task if that is over SlowHours; otherwise the one who earned most is praised.
Bool Function OwnerTalksToWorker()
	Actor owner = brothelOwner
	Float now = Utility.GetCurrentGameTime()
	Actor slowest = None
	Float slowestHours = -1.0
	Actor best = None
	Int bestEarned = -1
	Int i = 0
	While i <= workerCount
		Actor worker = StaffAt(i)
		If worker && worker != owner && !worker.IsDead() && worker.GetParentCell() == brothelCell && !IsInDeal(worker) \
				&& !InScene(worker) && owner.GetDistance(worker) <= OwnerTalkDistance
			Float last = StorageUtil.GetFloatValue(worker, "SNB_LastServed", -1.0)
			Float hours = 1000.0
			If last >= 0.0
				hours = (now - last) * 24.0
			EndIf
			If hours > slowestHours
				slowest = worker
				slowestHours = hours
			EndIf
			Int earned = StorageUtil.GetIntValue(worker, "SNB_Earned")
			If earned > bestEarned
				best = worker
				bestEarned = earned
			EndIf
		EndIf
		i += 1
	EndWhile
	If !slowest
		Return False
	EndIf
	String o = owner.GetDisplayName()
	Actor target = slowest
	String narration
	If slowestHours >= SlowHours
		String since = "has not had a single customer yet"
		If slowestHours < 1000.0
			since = "has not had a customer for " + (slowestHours as Int) + " hours"
		EndIf
		narration = o + " runs this brothel and is not pleased with " + slowest.GetDisplayName() + ": " + HeOf(slowest) + " " + since + " (" \
			+ Takings(slowest) + "). " + o + Gendered(" takes {him} to task about {his} falling takings and pushes {him} to win customers over, in a few lines.", slowest)
	Else
		target = best
		narration = o + " runs this brothel and is pleased with " + best.GetDisplayName() + " (" + Takings(best) + "). " \
			+ o + Gendered(" praises {his} work and encourages {him} to keep it up, in a few lines.", best)
	EndIf
	OwnerSpeaks(narration, target)
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Owner " + o + " talks to " + target.GetDisplayName() + " (" + Takings(target) + ")")
	EndIf
	Return True
EndFunction

String Function Takings(Actor worker)
	Return worker.GetDisplayName() + " (level " + WorkerLevel(worker) + " of " + MaxLevel + ") has served " + StorageUtil.GetIntValue(worker, "SNB_Served") + " customers and kept " \
		+ StorageUtil.GetIntValue(worker, "SNB_Earned") + " gold here in all"
EndFunction

; The NPC owner says something to listener, in the talk turn every pair waits for (see AcquireTalk).
Function OwnerSpeaks(String narration, Actor listener)
	Float startedAt = Utility.GetCurrentRealTime()
	If playerHoldsTalk || (playerWantsTalk && startedAt - playerWantsSince <= PlayerWaitTimeoutSeconds)
		Return
	EndIf
	talking = True
	talkingSince = startedAt
	SkyrimNetApi.DirectNarration(narration, brothelOwner, listener)
	WaitForSpeech(startedAt, -1)
	ReleaseTalk()
EndFunction

; ---------------------------------------------------------------------------------------------
; Workers
; ---------------------------------------------------------------------------------------------

Function ToggleWorker(Actor target)
	If !target
		Debug.Notification("$SNB_NoTarget")
		Return
	EndIf
	Int index = workers.Find(target)
	If index >= 0
		If IsHiredWorker(target) && IsInDeal(target)
			Debug.Notification("$SNB_WorkerBusy")
			Return
		EndIf
		RemoveWorkerAt(index)
		ShowWorkerCount()
		Debug.Notification("$SNB_WorkerRemoved")
		Return
	EndIf
	If target == Game.GetPlayer() || target.IsChild() || !IsPerson(target) || customers.Find(target) >= 0
		Debug.Notification("$SNB_NotEligible")
		Return
	EndIf
	; Men can work here too; whoever is aimed at is chosen on purpose, so either sex is taken.
	If workerCount >= MaxWorkers
		Debug.Notification("$SNB_WorkerListFull")
		Return
	EndIf
	RegisterWorker(target)
	ShowWorkerCount()
	Debug.Notification("$SNB_WorkerAdded")
EndFunction

Function RegisterWorker(Actor target)
	workers[workerCount] = target
	workerCount += 1
	target.AddToFaction(WorkerFaction())
	UntagDebtor(target)
	SkyrimNetApi.RegisterPersistentEvent(target.GetDisplayName() + Gendered(" works at the brothel now, selling {his} company for gold. {heC} " \
		+ WorkerAttitude(WorkerLevel(target)) + ".", target), target, None)
EndFunction

; MCM buttons: registers every female follower near the player, or unregisters every registered
; worker who is a follower, once the menu closes. Followers are told apart the vanilla way (a
; teammate, or in the current follower faction), which any follower framework keeps up.
Function RegisterFollowers()
	QueueAction("registerfollowers")
EndFunction

Function UnregisterFollowers()
	QueueAction("unregisterfollowers")
EndFunction

Bool Function IsFollower(Actor akActor)
	Return akActor.IsPlayerTeammate() || akActor.GetFactionRank(Game.GetFormFromFile(0x05C84E, "Skyrim.esm") as Faction) >= 0
EndFunction

Function DoRegisterFollowers()
	Actor player = Game.GetPlayer()
	Actor[] nearby = MiscUtil.ScanCellNPCs(player, 0.0, None, True)
	; Followers of the sexes the MCM's "Hired workers' sex" allows: women, men, or both.
	Int sex = GetModSettingInt("iHiredSex:General")
	Int count = 0
	Int i = 0
	While i < nearby.Length && workerCount < MaxWorkers
		Actor follower = nearby[i]
		If follower && follower != player && !follower.IsChild() && IsPerson(follower) \
				&& (sex == 2 || IsWoman(follower) == (sex == 0)) && IsFollower(follower) \
				&& workers.Find(follower) < 0 && customers.Find(follower) < 0
			RegisterWorker(follower)
			count += 1
		EndIf
		i += 1
	EndWhile
	ShowWorkerCount()
	If count == 0
		Debug.Notification("$SNB_NoFollowers")
	Else
		Debug.Notification(Phrase("followersAddedBefore", "") + count + Phrase("followersAddedAfter", " followers registered as workers."))
	EndIf
EndFunction

Function DoUnregisterFollowers()
	Int count = 0
	Int i = workerCount - 1
	While i >= 0
		If workers[i] && !IsHiredWorker(workers[i]) && IsFollower(workers[i])
			RemoveWorkerAt(i)
			count += 1
		EndIf
		i -= 1
	EndWhile
	ShowWorkerCount()
	If count == 0
		Debug.Notification("$SNB_NoFollowerWorkers")
	Else
		Debug.Notification(Phrase("followersRemovedBefore", "") + count + Phrase("followersRemovedAfter", " followers are no longer workers."))
	EndIf
EndFunction

; ---------------------------------------------------------------------------------------------
; The Manage Brothel power
; ---------------------------------------------------------------------------------------------

; A lesser power that opens a list menu (UIExtensions) with what the MCM does most: adding and
; closing brothels, the followers' bulk buttons, and the customer and hired-worker counts. It is a
; way in for players whose MCM list is full (SkyUI shows at most 128 menus). The menu changes the
; same settings as the MCM. Its text comes from strings.json.

Int Property ManagePowerID = 0x828 AutoReadOnly

; Called from Setup: the player gets the power once, and again if it was taken away.
Function GivePower()
	Spell power = Game.GetFormFromFile(ManagePowerID, PluginName) as Spell
	Actor player = Game.GetPlayer()
	If power && !player.HasSpell(power)
		player.AddSpell(power)
	EndIf
EndFunction

; Cast by the power: the menu opens from the quest's own update, like the MCM buttons' work.
Function OpenManageMenu()
	QueueAction("manage")
EndFunction

; The main list. A count or the customers' sex comes back to it once picked; the actions close it
; and run. Customers and hired workers are brought to the new counts once the menu is gone.
Function ManageMenu()
	Bool countsChanged = False
	Bool open = True
	While open
		String[] entries = new String[10]
		String current = Phrase("menuNone", "(none)")
		If brothelCell
			current = brothelCell.GetName()
		EndIf
		entries[0] = Phrase("menuCurrent", "Current brothel: ") + current + " (" + BrothelCount() + " / " + MaxUserBrothels + ")"
		entries[1] = Phrase("menuDesignate", "Add this interior as a brothel")
		entries[2] = Phrase("menuClose", "Close a brothel...")
		entries[3] = Phrase("menuRegisterFollowers", "Register female followers")
		entries[4] = Phrase("menuUnregisterFollowers", "Unregister followers")
		entries[5] = Phrase("menuCustomers", "Customers: ") + TargetCustomerCount()
		entries[6] = Phrase("menuCustomerSex", "Customers' sex: ") + CustomerSexName(GetModSettingInt("iCustomerSex:General"))
		entries[7] = Phrase("menuHired", "Hired workers: ") + TargetHiredCount()
		entries[8] = Phrase("menuHiredLevel", "Hired workers' starting level: ") + GetModSettingInt("iHiredLevel:General")
		entries[9] = Phrase("menuExit", "Close the menu")
		Int pick = PickFromList(entries)
		If pick == 1
			open = False
			DoDesignateBrothel()
		ElseIf pick == 2
			open = !PickBrothelToClose()
		ElseIf pick == 3
			open = False
			DoRegisterFollowers()
		ElseIf pick == 4
			open = False
			DoUnregisterFollowers()
		ElseIf pick == 5
			countsChanged = PickSetting("iCustomerCount:General", 0, MaxCustomers) || countsChanged
		ElseIf pick == 6
			countsChanged = PickCustomerSex() || countsChanged
		ElseIf pick == 7
			countsChanged = PickSetting("iHiredWorkers:General", 0, MaxHiredWorkers) || countsChanged
		ElseIf pick == 8
			PickSetting("iHiredLevel:General", 1, 10)
		ElseIf pick != 0
			open = False
		EndIf
	EndWhile
	If countsChanged
		SyncCounts()
	EndIf
EndFunction

; Shows one list and returns the index of the entry picked, or -1 when it was closed without one.
Int Function PickFromList(String[] entries)
	UIListMenu menu = UIExtensions.GetMenu("UIListMenu") as UIListMenu
	If !menu
		Debug.Notification(Phrase("menuMissing", "UIExtensions is missing: the brothel menu cannot open."))
		Return -1
	EndIf
	Int i = 0
	While i < entries.Length
		menu.AddEntryItem(entries[i])
		i += 1
	EndWhile
	menu.OpenMenu()
	Return menu.GetResultInt()
EndFunction

; A number list from low to high, the setting's value marked; True when a new value was picked.
Bool Function PickSetting(String setting, Int low, Int high)
	Int value = GetModSettingInt(setting)
	String[] entries = Utility.CreateStringArray(high - low + 2)
	Int i = 0
	While i <= high - low
		entries[i] = (low + i) as String
		If low + i == value
			entries[i] = entries[i] + Phrase("menuSelected", "  (now)")
		EndIf
		i += 1
	EndWhile
	entries[i] = Phrase("menuBack", "Back")
	Int pick = PickFromList(entries)
	If pick < 0 || pick > high - low || low + pick == value
		Return False
	EndIf
	SetModSettingInt(setting, low + pick)
	Return True
EndFunction

Bool Function PickCustomerSex()
	Int value = GetModSettingInt("iCustomerSex:General")
	String[] entries = new String[4]
	Int i = 0
	While i < 3
		entries[i] = CustomerSexName(i)
		If i == value
			entries[i] = entries[i] + Phrase("menuSelected", "  (now)")
		EndIf
		i += 1
	EndWhile
	entries[3] = Phrase("menuBack", "Back")
	Int pick = PickFromList(entries)
	If pick < 0 || pick > 2 || pick == value
		Return False
	EndIf
	SetModSettingInt("iCustomerSex:General", pick)
	Return True
EndFunction

String Function CustomerSexName(Int sex)
	If sex == 1
		Return Phrase("menuSexWomen", "Women only")
	ElseIf sex == 2
		Return Phrase("menuSexHalf", "Half and half")
	EndIf
	Return Phrase("menuSexMen", "Men only")
EndFunction

; The brothel list, then a second list to make sure; True when one was closed.
Bool Function PickBrothelToClose()
	If BrothelCount() == 0
		Debug.Notification(Phrase("menuNoBrothel", "You have no brothel to close."))
		Return False
	EndIf
	String[] entries = Utility.CreateStringArray(MaxUserBrothels + 1)
	Int[] slots = Utility.CreateIntArray(MaxUserBrothels + 1, -1)
	Int count = 0
	Int i = 0
	While i < MaxUserBrothels
		If brothelCells[i]
			entries[count] = (i + 1) + ": " + brothelCells[i].GetName()
			slots[count] = i
			count += 1
		EndIf
		i += 1
	EndWhile
	entries[count] = Phrase("menuBack", "Back")
	entries = Utility.ResizeStringArray(entries, count + 1)
	Int pick = PickFromList(entries)
	If pick < 0 || pick >= count
		Return False
	EndIf
	Int slot = slots[pick]
	String[] confirm = new String[2]
	confirm[0] = Phrase("menuCloseConfirm", "Close ") + brothelCells[slot].GetName() + Phrase("menuCloseConfirmAfter", "")
	confirm[1] = Phrase("menuBack", "Back")
	If PickFromList(confirm) != 0
		Return False
	EndIf
	CloseBrothel(slot)
	Return True
EndFunction

; Takes the worker at this place off the list; a hired worker leaves the game with it.
Function RemoveWorkerAt(Int index)
	Actor worker = workers[index]
	workers[index] = workers[workerCount - 1]
	workers[workerCount - 1] = None
	workerCount -= 1
	If worker
		worker.RemoveFromFaction(WorkerFaction())
		ForgetScout(worker)
		If GetModSettingBool("bScoutDebtors:General")
			TagDebtor(worker)
		EndIf
		If IsHiredWorker(worker)
			worker.Disable()
			worker.Delete()
		EndIf
	EndIf
EndFunction

; A humanoid NPC: has ActorTypeNPC, so creatures, animals and the like are left out.
Bool Function IsPerson(Actor akActor)
	Return akActor.HasKeyword(Game.GetFormFromFile(0x013794, "Skyrim.esm") as Keyword)
EndFunction

; The MCM's worker list: a menu control whose options are the registered workers, refilled each
; time the menu opens. A trailing " *" marks a worker who is in the brothel right now.
; MCM Helper keeps the drawn page and the menus' options in a cache with no locking, and draws the
; page while OnConfigOpen may still be running. Rewriting menu options or calling RefreshMenu then
; crashed the game (a std::bad_alloc in MenuControl::GetShortText), most likely with Papyrus Tweaks'
; bSpeedUpNativeCalls, which runs RefreshMenu off the main thread. So on opening only the values are
; set (the setting store, not the page cache); the menus' options are set and the page redrawn in
; OnPageSelect, which MCM Helper sends once a page has been drawn.
Event OnConfigOpen()
	DropMissingWorkers()
	ShowWorkerCount()
	ShowBrothelName()
	ShowBrothelCount()
	ShowOwner()
	ShowLevels()
EndEvent

Event OnPageSelect(String a_page)
	If a_page == ""
		Return
	EndIf
	RefreshWorkerMenu()
	RefreshOwnerMenu()
	RefreshBrothelMenu()
	RefreshBannedMenu()
	ShowLevels()
	RefreshMenu()
EndEvent

Function RefreshWorkerMenu()
	DropMissingWorkers()
	String[] names
	If workerCount == 0
		names = new String[1]
		names[0] = "$SNB_None"
	Else
		names = Utility.CreateStringArray(workerCount)
		Int i = 0
		While i < workerCount
			names[i] = workers[i].GetDisplayName()
			If brothelCell && workers[i].GetParentCell() == brothelCell
				names[i] = names[i] + " *"
			EndIf
			i += 1
		EndWhile
	EndIf
	; MCM Helper keeps a menu's value as the picked option's text, not its index, so the pick is
	; found again by its text in the list shown.
	workerMenuNames = names
	SetMenuOptions("sWorkerPick:General", names, names)
	; The pick stays when the page changes (the Debug page acts on it), unless that worker is gone.
	If names.Find(GetModSettingString("sWorkerPick:General")) < 0
		SetModSettingString("sWorkerPick:General", names[0])
	EndIf
	ShowWorkerCount()
EndFunction

; The worker list as last shown in the MCM.
String[] workerMenuNames

Function ShowWorkerCount()
	SetModSettingString("sWorkerCount:General", workerCount as String)
EndFunction

; MCM button: unregisters the worker picked in the list.
Function UnregisterPickedWorker()
	Int index = -1
	If workerMenuNames
		index = workerMenuNames.Find(GetModSettingString("sWorkerPick:General"))
	EndIf
	If index >= 0 && index < workerCount
		If IsHiredWorker(workers[index]) && IsInDeal(workers[index])
			Debug.Notification("$SNB_WorkerBusy")
		Else
			RemoveWorkerAt(index)
			Debug.Notification("$SNB_WorkerRemoved")
		EndIf
	EndIf
	RefreshWorkerMenu()
	RefreshMenu()
EndFunction

; Workers whose references are gone, for example from an uninstalled follower mod.
Function DropMissingWorkers()
	Int i = workerCount - 1
	While i >= 0
		If !workers[i]
			workers[i] = workers[workerCount - 1]
			workers[workerCount - 1] = None
			workerCount -= 1
		EndIf
		i -= 1
	EndWhile
EndFunction

; ---------------------------------------------------------------------------------------------
; Deal slots
; ---------------------------------------------------------------------------------------------

Function ResetDeals()
	Int i = 0
	While dealSpots && i < dealSpots.Length
		ReleaseHold(i)
		DeleteSpot(i)
		i += 1
	EndWhile
	dealBeds = new ObjectReference[13]
	dealSpots = new ObjectReference[13]
	dealCenters = new ObjectReference[13]
	dealWorkers = new Actor[13]
	dealCustomers = new Actor[13]
	dealStates = new Int[13]
	dealThreads = new Int[13]
	dealOStim = new Bool[13]
	dealSerials = new Int[13]
	dealStarted = new Float[13]
	dealIdleRuns = new Int[13]
	dealPaid = new Bool[13]
	dealPaidWorker = new Int[13]
	dealPaidOwner = new Int[13]
	dealSolicited = new Bool[13]
	dealAnsweredAt = new Float[13]
EndFunction

; How many workers may be with customers at once (MCM, 1 to MaxConcurrentWorkers). The player's
; own deal does not count against it.
Int Function MaxConcurrent()
	Int count = GetModSettingInt("iMaxConcurrent:General")
	If count < 1
		Return 1
	ElseIf count > MaxConcurrentWorkers
		Return MaxConcurrentWorkers
	EndIf
	Return count
EndFunction

Int Function OpenDealCount()
	Int count = 0
	Int i = 0
	While i < DealSlots
		If dealStates[i] != DealFree
			count += 1
		EndIf
		i += 1
	EndWhile
	Return count
EndFunction

Int Function WorkerDealCount()
	Actor player = Game.GetPlayer()
	Int count = 0
	Int i = 0
	While i < DealSlots
		If dealStates[i] != DealFree && dealWorkers[i] != player
			count += 1
		EndIf
		i += 1
	EndWhile
	Return count
EndFunction

Bool Function IsInDeal(Actor akActor)
	Int i = 0
	While akActor && i < DealSlots
		If dealStates[i] != DealFree && (dealWorkers[i] == akActor || dealCustomers[i] == akActor)
			Return True
		EndIf
		i += 1
	EndWhile
	Return False
EndFunction

; Claims a free slot for the pair, or returns -1 if none is free or either of them is already in a
; deal (another serving thread may have picked them meanwhile).
Int Function ReserveDeal(Actor worker, Actor customer)
	; No new deal while the brothels change (see the brothels' gate): the pair may be leaving. That
	; takes a few seconds (right after walking in, say), so the deal waits for it rather than fail
	; with "busy"; the claim below runs with nothing in between, so it is still atomic.
	Float waited = 0.0
	While !GateOpen() && waited < 15.0
		Utility.Wait(0.25)
		waited += 0.25
	EndWhile
	If !GateOpen() || IsInDeal(worker) || IsInDeal(customer) || !brothelCell 			|| worker.GetParentCell() != brothelCell || customer.GetParentCell() != brothelCell
		Return -1
	EndIf
	Int i = 0
	While i < DealSlots
		If dealStates[i] == DealFree
			dealStates[i] = DealApproaching
			dealWorkers[i] = worker
			dealCustomers[i] = customer
			dealThreads[i] = -1
			nextSerial += 1
			dealSerials[i] = nextSerial
			dealStarted[i] = Utility.GetCurrentRealTime()
			dealAnsweredAt[i] = 0.0
			ScheduleWatchdog()
			; A visitor from town goes home once this deal is over, whatever its outcome.
			Int visitor = visitors.Find(customer)
			If visitor >= 0
				visitorServed[visitor] = True
			EndIf
			Return i
		EndIf
		i += 1
	EndWhile
	Return -1
EndFunction

; Whether the slot still holds the deal its serving thread opened.
Bool Function DealAlive(Int slot, Int serial)
	Return dealStates[slot] != DealFree && dealSerials[slot] == serial
EndFunction

Function ReleaseDeal(Int slot)
	Actor customer = dealCustomers[slot]
	; A deal that ends before its scene played (the scene failed, a timeout, the player walked away)
	; gives the gold back; one whose scene played keeps it. The payment is taken off the deal here,
	; before any call that lets another thread in: two threads releasing the same deal (a brothel
	; switch and a failed scene, say) both refunded it before 0.4.7.
	Actor paidWorker = dealWorkers[slot]
	Int refundWorker = 0
	Int refundOwner = 0
	If dealPaid[slot] && dealStates[slot] != DealInScene
		refundWorker = dealPaidWorker[slot]
		refundOwner = dealPaidOwner[slot]
	EndIf
	dealPaid[slot] = False
	dealPaidWorker[slot] = 0
	dealPaidOwner[slot] = 0
	ReleaseHold(slot)
	If refundWorker + refundOwner > 0
		RefundDeal(paidWorker, customer, refundWorker, refundOwner)
	EndIf
	dealSolicited[slot] = False
	dealStates[slot] = DealFree
	dealIdleRuns[slot] = 0
	dealWorkers[slot] = None
	dealCustomers[slot] = None
	dealThreads[slot] = -1
	dealOStim[slot] = False
	dealBeds[slot] = None
	dealCenters[slot] = None
	DeleteSpot(slot)
	DismissIfOverCount(customer)
EndFunction

; SyncCustomers leaves a customer in a deal alone, so one who was in a deal when the MCM count went
; down (to 0, say) stays until the deal ends; then he leaves too.
Function DismissIfOverCount(Actor customer)
	If !customer
		Return
	EndIf
	Int index = customers.Find(customer)
	If index < 0 || IsInDeal(customer) || InScene(customer)
		Return
	EndIf
	Bool woman = IsWoman(customer)
	Int same = 0
	Int i = 0
	While i < customers.Length
		If customers[i] && IsWoman(customers[i]) == woman
			same += 1
		EndIf
		i += 1
	EndWhile
	Int target = TargetWomenCount()
	If !woman
		target = TargetCustomerCount() - target
	EndIf
	If same > target
		customers[index] = None
		customer.Disable()
		customer.Delete()
	EndIf
EndFunction

Function DeleteSpot(Int slot)
	If dealSpots[slot]
		dealSpots[slot].Disable()
		dealSpots[slot].Delete()
		dealSpots[slot] = None
	EndIf
EndFunction

; Marks where the customer stands now, a spot an NPC can reach, as a fallback place for the scene.
Function MarkCustomerSpot(Int slot)
	dealSpots[slot] = dealCustomers[slot].PlaceAtMe(Game.GetForm(0x00003B), 1, False, False) ; XMarker
EndFunction

; Held by the pair picking a bed (see StartBrothelScene); a pick that never let go (a thread cut off
; by a load) is taken over after BedPickTimeoutSeconds. PickBed renews the time at every bed it
; looks at: in a brothel with many beds a busy Papyrus took over 15 seconds for one search, the next
; pair took the lock as stale, and two pairs picked the same bed.
Bool pickingBed
Float pickingBedSince
Float Property BedPickTimeoutSeconds = 15.0 AutoReadOnly

Function LockBedPick()
	; The time is read before the check, and the flag and its time are set together: a call to
	; another script lets other threads in, and one coming in between them read the old time, took
	; the lock as stale and picked the same bed.
	Float now = Utility.GetCurrentRealTime()
	While pickingBed && now - pickingBedSince < BedPickTimeoutSeconds
		Utility.Wait(0.2)
		now = Utility.GetCurrentRealTime()
	EndWhile
	pickingBed = True
	pickingBedSince = now
EndFunction

; The best bed in the brothel that nobody uses, sleeps in, stands on, or has been given to another
; pair: a double bed before a single one (SexLab's bed scenes are made for a double bed and spill
; over a single one), a single bed before a bedroll, and the nearest of the kind. The furniture in
; range is scanned directly: SexLab's FindBeds left out the Bannered Mare's rented beds, and its
; FindBed with IgnoreUsed returns beds in use.
ObjectReference Function PickBed(Actor worker, Actor[] positions, Bool ostim)
	ObjectReference[] found = PO3_SKSEFunctions.FindAllReferencesOfFormType(worker, FormTypeFurniture, BedSearchRadius)
	Bool logging = GetModSettingBool("bDebugLog:General")
	If logging
		DebugLog("Bed search for " + worker.GetDisplayName() + ": " + found.Length + " furniture in range")
	EndIf
	ObjectReference bed = None
	Int bedTypeChosen = 0
	Float bedDistance = 0.0
	; With no furniture P+ offers every scene; on furniture it knows, only that furniture's. 1.6x
	; takes only the beds in its own list, which BedTypeOf already keeps to, so it needs no check.
	Int anywhereCount = 0
	If !legacySexLab && !ostim
		anywhereCount = skyrimnet_BrothelSLP.SceneCount(sexLabApi, positions, "", 1, None)
	EndIf
	Int i = 0
	While i < found.Length
		pickingBedSince = Utility.GetCurrentRealTime() ; still picking: see LockBedPick
		ObjectReference candidate = found[i]
		Int bedType = BedTypeOf(candidate, ostim)
		If bedType > 0
			Float distance = worker.GetDistance(candidate)
			Float dz = candidate.GetPositionZ() - worker.GetPositionZ()
			Bool usable = !candidate.IsDisabled() && candidate.GetParentCell() == brothelCell && Math.abs(dz) <= BedSearchRadiusZ \
				&& dealBeds.Find(candidate) < 0 && BedAvailable(candidate, ostim) && !BedOccupied(candidate, positions)
			If logging
				DebugLog("  " + candidate.GetDisplayName() + " [" + candidate.GetFormID() + "] " \
					+ PO3_SKSEFunctions.GetFormEditorID(candidate.GetBaseObject()) + " type=" + bedType \
					+ " sexLabBed=" + IsSexLabBed(candidate, ostim) \
					+ " dist=" + (distance as Int) + " dz=" + (dz as Int) \
					+ " sameCell=" + (candidate.GetParentCell() == brothelCell) + " takenByPair=" + (dealBeds.Find(candidate) >= 0) + " occupied=" + BedOccupied(candidate, positions) \
					+ " available=" + BedAvailable(candidate, ostim) + " usable=" + usable)
			EndIf
			; SexLab's bed types rank them: 3 double, 2 single, 1 bedroll.
			Bool better = !bed || bedType > bedTypeChosen || (bedType == bedTypeChosen && distance < bedDistance)
			If usable && better && !legacySexLab && !ostim
				; Only a candidate that would be chosen is checked, as the lookup takes a moment.
				Int onBedCount = skyrimnet_BrothelSLP.SceneCount(sexLabApi, positions, "", 2, candidate)
				If onBedCount == 0 || onBedCount >= anywhereCount
					usable = False
				EndIf
				If logging
					DebugLog("    SexLab scenes here: " + onBedCount + " of " + anywhereCount + "; known bed=" + usable)
				EndIf
			EndIf
			If usable && better
				bed = candidate
				bedTypeChosen = bedType
				bedDistance = distance
			EndIf
		EndIf
		i += 1
	EndWhile
	If bed
		sampleBed = bed
		sampleBedCell = brothelCell
	EndIf
	If logging
		If bed
			DebugLog("  -> chose " + bed.GetDisplayName() + " [" + bed.GetFormID() + "]")
		Else
			DebugLog("  -> nothing free; the scene starts without a bed")
		EndIf
	EndIf
	Return bed
EndFunction

; SexLab's bed type (1 bedroll, 2 single, 3 double); furniture SexLab does not class as a bed but
; whose editor ID names one counts as a single bed. Whether SexLab really plays bed animations on it
; is checked separately in PickBed: on furniture it does not know (CommonBed01L, for one) it picks
; standing animations, plays them at the furniture's origin, and the bed pushes the pair apart.
; Under 1.6x, which has no such check, only the beds in SexLab's own list count, and under OStim only
; the furniture it classes as a bed.
Int Function BedTypeOf(ObjectReference ref, Bool ostim)
	If ostim
		Return skyrimnet_BrothelOS.BedType(ref)
	ElseIf legacySexLab
		Return skyrimnet_BrothelSL16.BedType(sexLabApi, ref)
	EndIf
	Int bedType = skyrimnet_BrothelSLP.BedType(sexLabApi, ref)
	If bedType > 0
		Return bedType
	EndIf
	String editorID = PO3_SKSEFunctions.GetFormEditorID(ref.GetBaseObject())
	If StringUtil.Find(editorID, "Bedroll") >= 0
		Return BedTypeBedroll
	ElseIf StringUtil.Find(editorID, "Bed") >= 0
		Return 2
	EndIf
	Return 0
EndFunction

; With "Debug log" on (MCM), lines go to Data/SKSE/Plugins/skyrimnet_Brothel_debug.log; under MO2
; that file lands in the overwrite folder.
Function DebugLog(String line)
	MiscUtil.WriteToFile("Data/SKSE/Plugins/skyrimnet_Brothel_debug.log", line + "\n", True, True)
EndFunction

; Whether ref is far enough from every other pair's scene.
Bool Function ClearOfOtherScenes(ObjectReference ref, Int slot)
	Int i = 0
	While i < DealSlots
		If i != slot && dealCenters[i] && ref.GetDistance(dealCenters[i]) < SceneSpacing
			Return False
		EndIf
		i += 1
	EndWhile
	Return True
EndFunction

; A scene SexLab gave up on after it seemed to play sends no end hook either: once neither of the
; pair has been in a SexLab scene at two watchdog runs in a row, the deal is cleared, unpaid, so the
; pair (or the player) can take the next one. Two runs, so an end hook still on its way pays first.
Function ClearStalledDeals()
	Float now = Utility.GetCurrentRealTime()
	Int i = 0
	While i < DealSlots
		If dealStates[i] == DealInScene && now - dealStarted[i] > SceneTimeoutSeconds
			ReleaseDeal(i)
		ElseIf dealStates[i] == DealInScene && HasFramework() && IdleDeal(i)
			dealIdleRuns[i] = dealIdleRuns[i] + 1
			If dealIdleRuns[i] >= 2
				; Each call below can let another thread in too: only the pair IdleDeal saw is cleared.
				Actor idleWorker = dealWorkers[i]
				Actor idleCustomer = dealCustomers[i]
				StepOffBed(i)
				If dealStates[i] == DealInScene && dealWorkers[i] == idleWorker && dealCustomers[i] == idleCustomer
					ReleaseDeal(i)
					If GetModSettingBool("bDebugLog:General")
						DebugLog("Scene for " + idleWorker.GetDisplayName() + " and " + idleCustomer.GetDisplayName() \
							+ " stopped without an end hook; deal cleared")
					EndIf
				EndIf
			EndIf
		ElseIf dealStates[i] == DealInScene
			dealIdleRuns[i] = 0
		ElseIf dealStates[i] != DealFree && now - dealStarted[i] > BusyTimeoutSeconds
			ReleaseDeal(i)
		EndIf
		i += 1
	EndWhile
EndFunction

; Whether neither of the pair in this slot's scene is in a scene of the framework any more. The
; look calls into another script, which lets other threads in: the scene's end could release the
; deal meanwhile, and another pair could take the slot. The pair is noted first, and the answer is
; True only when the same pair is still in the slot, in its scene, afterwards.
Bool Function IdleDeal(Int slot)
	Actor worker = dealWorkers[slot]
	Actor customer = dealCustomers[slot]
	Int threadID = dealThreads[slot]
	Bool ostim = dealOStim[slot]
	If !worker || !customer || InSceneOf(ostim, worker) || InSceneOf(ostim, customer)
		Return False
	EndIf
	Return dealStates[slot] == DealInScene && dealWorkers[slot] == worker && dealCustomers[slot] == customer \
		&& dealThreads[slot] == threadID
EndFunction

; ---------------------------------------------------------------------------------------------
; Serving a customer
; ---------------------------------------------------------------------------------------------

; quiet: from the automatic timer, which keeps routine "nothing to do" notifications to itself.
Function ServeCustomer(Bool quiet)
	If !brothelCell
		Notify("$SNB_NoBrothel", quiet)
		Return
	EndIf
	If Game.GetPlayer().GetParentCell() != brothelCell
		Notify("$SNB_NotInBrothel", quiet)
		Return
	EndIf
	If WorkerDealCount() >= MaxConcurrent()
		Notify("$SNB_Busy", quiet)
		Return
	EndIf
	Actor worker = PickWorker(PlayerInAutoServe())
	If !worker
		Notify("$SNB_NoWorker", quiet)
		If !quiet && GetModSettingBool("bDebugLog:General")
			LogWorkersNotFree()
		EndIf
		Return
	EndIf
	Actor customer = PickCustomer(worker)
	If !customer
		Notify("$SNB_NoCustomer", quiet)
		Return
	EndIf
	ServePair(worker, customer, quiet)
EndFunction

; The customer walks over to this worker and makes his offer: ServeCustomer's pick, or the pair the
; owner put together. With the player as the worker, the player answers (ServePlayerWith).
Function ServePair(Actor worker, Actor customer, Bool quiet)
	If worker == Game.GetPlayer()
		ServePlayerWith(customer)
		Return
	EndIf
	Int slot = ReserveDeal(worker, customer)
	If slot < 0
		; Another press or the timer took one of the pair meanwhile: no free worker after all. "Busy"
		; is kept for the pairs-at-once limit; here it read as if that limit had been reached.
		Notify("$SNB_NoWorker", quiet)
		Return
	EndIf
	Int serial = dealSerials[slot]
	MarkCustomerSpot(slot)
	AnnounceApproach(customer, worker)

	ApproachWorker(customer, worker)
	If !AcquireTalk(slot, serial)
		Return
	EndIf
	dealStates[slot] = DealPending
	Float offeredAt = Utility.GetCurrentRealTime()
	Bool alwaysAccept = GetModSettingBool("bAlwaysAccept:General")
	; Narration is taken as something that has already happened, and the speaker reacts to it: told
	; that the offer was made (and accepted), the customer opened with "a fine answer". So it only
	; says he is about to ask, and he voices the offer himself. That she always accepts is
	; background she knows, not an event anyone reacts to.
	If alwaysAccept
		SkyrimNetApi.RegisterPersistentEvent(worker.GetDisplayName() + " works at this brothel and accepts every paying customer.", worker, customer)
	EndIf
	SkyrimNetApi.DirectNarration(OfferNarration(customer, worker), customer, worker)
	; With "always accept", knowing that she accepts did not keep the LLM from having her answer
	; "get lost" before the scene started anyway. So once the offer has been spoken, she is told
	; that she accepts, and says so.
	If alwaysAccept
		WaitForSpeech(offeredAt, slot)
		If !DealAlive(slot, serial)
			ReleaseTalk()
			Return
		EndIf
		offeredAt = Utility.GetCurrentRealTime()
		dealStates[slot] = DealAccepted
		PayForDeal(slot)
		SkyrimNetApi.DirectNarration(worker.GetDisplayName() + " accepts " + customer.GetDisplayName() + "'s offer, takes the " \
			+ GetModSettingInt("iPayment:General") + " gold " + HeOf(customer) + " has just handed over and agrees to spend the night with " + customer.GetDisplayName() \
			+ Gendered(". {heC} now tells ", worker) + customer.GetDisplayName() + Gendered(" so in {his} own words, " + AcceptManner(WorkerLevel(worker)) + ".", worker) + LevelContext(worker), worker, customer)
	EndIf

	; The worker answers through AcceptCustomerOffer / RefuseCustomerOffer as the conversation goes.
	; With "always accept" there is nothing to wait for: the scene follows the exchange.
	Float waited = 0.0
	While !alwaysAccept && DealAlive(slot, serial) && dealStates[slot] == DealPending && waited < DealTimeoutSeconds && !AnswerSpoken(slot)
		KeepClose(slot)
		Utility.Wait(0.5)
		waited += 0.5
	EndWhile
	If !DealAlive(slot, serial)
		ReleaseTalk()
		Return
	EndIf
	If dealStates[slot] == DealRefused
		Debug.Notification("$SNB_Refused")
		ReleaseTalk()
		ReleaseDeal(slot)
		Return
	EndIf
	; Accepted, or no answer in time: let the last line finish, then one beat before the scene.
	dealStates[slot] = DealAccepted
	PayForDeal(slot)
	WaitForSpeech(offeredAt, slot)
	ReleaseTalk()
	Utility.Wait(1.5)
	If DealAlive(slot, serial)
		StartBrothelScene(slot)
	EndIf
EndFunction

; The player's own customer, on its own hotkey only: a customer walks up and makes the offer,
; and the player answers in a message box. Players need no registering, and the player's deal
; does not count against the MCM's limit on workers at once.
Function ServePlayer()
	PlayerTrace("hotkey pressed")
	If !brothelCell
		Debug.Notification("$SNB_NoBrothel")
		Return
	EndIf
	Actor player = Game.GetPlayer()
	If player.GetParentCell() != brothelCell
		Debug.Notification("$SNB_NotInBrothel")
		Return
	EndIf
	If IsInDeal(player) || InScene(player)
		PlayerTrace("stopped: already in a deal (" + IsInDeal(player) + ") or a SexLab scene (" + InScene(player) + ")")
		Debug.Notification("$SNB_PlayerBusy")
		Return
	EndIf
	Actor customer = PickCustomer(player)
	If !customer
		PlayerTrace("stopped: no free customer")
		Debug.Notification("$SNB_NoCustomer")
		Return
	EndIf
	ServePlayerWith(customer)
EndFunction

; The customer walks up to the player and makes his offer: from the player's own hotkey, automatic
; serving with the player included, or an NPC owner's recommendation.
Function ServePlayerWith(Actor customer)
	Actor player = Game.GetPlayer()
	If IsInDeal(player) || InScene(player)
		Debug.Notification("$SNB_PlayerBusy")
		Return
	EndIf
	Int slot = ReserveDeal(player, customer)
	If slot < 0
		Debug.Notification("$SNB_PlayerBusy")
		Return
	EndIf
	Int serial = dealSerials[slot]
	MarkCustomerSpot(slot)
	AnnounceApproach(customer, player)

	PlayerTrace("customer " + customer.GetDisplayName() + " in slot " + slot)
	PlayerTrace("timing: walk start t=" + Utility.GetCurrentRealTime())
	; No worker starts a new conversation while the customer walks over (AcquireTalk).
	PlayerWantsTalk()
	ApproachWorker(customer, player)
	PlayerTrace("timing: arrived t=" + Utility.GetCurrentRealTime())
	If talking
		Debug.Notification("$SNB_WaitingTurn")
	EndIf
	If !AcquireTalk(slot, serial)
		PlayerTrace("stopped: the deal was cleared while waiting to talk")
		Return
	EndIf
	PlayerTrace("timing: talk turn t=" + Utility.GetCurrentRealTime())
	If ChoicesReady() && ServePlayerWithChoices(slot, serial)
		Return
	EndIf
	Float offeredAt = Utility.GetCurrentRealTime()
	SkyrimNetApi.DirectNarration(OfferNarration(customer, player), customer, player)
	WaitForSpeech(offeredAt, slot)
	ReleaseTalk()
	If !DealAlive(slot, serial)
		PlayerTrace("stopped: the deal was cleared during the offer")
		Return
	EndIf
	; The box would not show over an open menu (dialogue, inventory...).
	Float menuWait = 0.0
	While Utility.IsInMenuMode() && menuWait < 60.0
		KeepClose(slot)
		Utility.Wait(0.5)
		menuWait += 0.5
	EndWhile
	PlayerTrace("showing the offer box")

	Message offerBox = Game.GetFormFromFile(PlayerOfferMsgID, PluginName) as Message
	If offerBox.Show() != 0
		SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + " turned down " + customer.GetDisplayName() + "'s offer.", player, customer)
		Debug.Notification("$SNB_PlayerRefused")
		ReleaseDeal(slot)
		Return
	EndIf
	SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + " accepted " + customer.GetDisplayName() + "'s offer.", player, customer)
	dealStates[slot] = DealAccepted
	PayForDeal(slot)
	Utility.Wait(1.0)
	If DealAlive(slot, serial)
		StartBrothelScene(slot)
	Else
		PlayerTrace("stopped: the deal was cleared after accepting")
	EndIf
EndFunction

; ---------------------------------------------------------------------------------------------
; The player's answers through the built-in Player Choices (skyrimnet_BrothelChoices)
; ---------------------------------------------------------------------------------------------

; The player answers the customer in the vanilla dialogue menu with AI-written lines in their own
; voice: accept, accept reluctantly or refuse; on accepting, the customer asks for a position and the
; player picks one of the SexLab position tags that have a scene for this pair (positions.json).
; skyrimnet_BrothelChoices is SkyrimNet Player Choices built in under its own names, so it runs
; beside the standalone mod. When it cannot start, the player answers in the message box.
String Property ChoicesTagOffer = "SNB_Offer" AutoReadOnly
String Property ChoicesTagPosition = "SNB_Position" AutoReadOnly
String Property PositionsFile = "../skyrimnet_Brothel/positions.json" AutoReadOnly
Int Property MaxPositionChoices = 4 AutoReadOnly
; AskPlayer's results besides a choice's index: walked away (-1), no pick, and could not ask.
Int Property ChoiceLeft = -1 AutoReadOnly
Int Property ChoiceNone = -2 AutoReadOnly
Int Property ChoiceUnavailable = -3 AutoReadOnly

; The choices conversation in progress, filled by its mod events.
String choiceTag
Int choiceIndex
Bool choiceEnded
; Whether the customer answered the player's last pick himself (see AskPlayer), and the line picked.
Bool lastAskAnswered = True
String choiceText

Int Property ChoicesQuestID = 0x00080D AutoReadOnly

skyrimnet_BrothelChoices Function Choices()
	Return Game.GetFormFromFile(ChoicesQuestID, PluginName) as skyrimnet_BrothelChoices
EndFunction

Bool Function ChoicesReady()
	Return Choices() != None
EndFunction

Event OnChoicesReplyChosen(Form akNpc, String asTag, Int aiIndex, String asText)
	If asTag == choiceTag && asTag != ""
		choiceIndex = aiIndex
		choiceText = asText
	EndIf
EndEvent

Event OnChoicesEnded(Form akNpc, String asTag, Int aiReason)
	If asTag == choiceTag && asTag != ""
		choiceEnded = True
	EndIf
EndEvent

; Runs one choices conversation with the customer and waits until the customer has answered
; the player's pick. Returns the index of the picked intent, ChoiceLeft, ChoiceNone (the menu closed,
; the LLM failed, or no answer in three minutes), or ChoiceUnavailable when it could not start.
; customerAnswers False: the customer does not answer the pick; the caller has him react, and
; lastAskAnswered says whether that applied. playerSpeaksFirst: the
; player opens the conversation with the picked line (the owner recommending a worker). slot -1:
; no deal yet. returnOnPick: returns as soon as the player has picked, while the customer may
; still be answering; he is no longer held in place, and the caller keeps the talking turn until
; he is done (ReleaseTalkAfterChoices).
Int Function AskPlayer(Actor customer, String theme, String situation, String[] intents, String tag, Int slot, Bool customerAnswers = True, Bool playerSpeaksFirst = False, String answerNote = "", Bool returnOnPick = False)
	skyrimnet_BrothelChoices engine = Choices()
	If !engine || !intents
		Return ChoiceUnavailable
	EndIf
	Float waited = 0.0
	While !engine.IsIdle() && waited < 30.0
		KeepClose(slot)
		Utility.Wait(0.5)
		waited += 0.5
	EndWhile
	choiceTag = tag
	choiceIndex = ChoiceNone
	choiceEnded = False
	lastAskAnswered = customerAnswers
	choiceText = ""
	Bool started = engine.StartFromApi(customer, playerSpeaksFirst, theme, situation, intents, tag, lastAskAnswered, answerNote)
	If !started
		choiceTag = ""
		Return ChoiceUnavailable
	EndIf
	waited = 0.0
	While !choiceEnded && waited < 180.0 && !(returnOnPick && choiceIndex != ChoiceNone)
		Utility.Wait(0.5)
		waited += 0.5
	EndWhile
	If !choiceEnded && choiceIndex != ChoiceNone
		engine.LetSpeakerGo()
	EndIf
	choiceTag = ""
	Return choiceIndex
EndFunction

; With the scene already starting, the customer may still be answering the pick (returnOnPick):
; the talking turn is kept until he is done, so no other pair talks over him.
Function ReleaseTalkAfterChoices()
	skyrimnet_BrothelChoices engine = Choices()
	Float waited = 0.0
	While engine && !engine.IsIdle() && waited < 45.0
		Utility.Wait(0.5)
		waited += 0.5
	EndWhile
	ReleaseTalk()
	RelockPlayerScenes()
EndFunction

; ServePlayer's answer and scene through the choices menu. False when it could not take the offer
; at all, so the message box takes over; True when the deal has been dealt with here.
Bool Function ServePlayerWithChoices(Int slot, Int serial)
	Actor player = Game.GetPlayer()
	Actor customer = dealCustomers[slot]
	Int payment = GetModSettingInt("iPayment:General")
	String[] answers = new String[3]
	answers[0] = "accept the offer willingly"
	answers[1] = "accept the offer, but reluctantly"
	answers[2] = "refuse the offer"
	PlayerTrace("asking through the choices menu")
	; The customer does not answer the pick here: on accepting, his reaction and his question about
	; the position are one line, written with the position choices (AskPosition), one LLM call
	; instead of two.
	Int answer = AskPlayer(customer, "a paid offer: " + customer.GetDisplayName() + " wants " + player.GetDisplayName() \
		+ "'s company tonight for " + payment + " gold", OfferNarration(customer, player), answers, ChoicesTagOffer, slot, False)
	Bool reactionOwed = !lastAskAnswered
	If answer == ChoiceUnavailable
		PlayerTrace("the choices menu could not start; using the message box")
		Return False
	EndIf
	If !DealAlive(slot, serial)
		ReleaseTalk()
		Return True
	EndIf
	If answer != 0 && answer != 1
		If reactionOwed && answer == 2
			CustomerReacts(customer, player.GetDisplayName() + " has just turned down " + customer.GetDisplayName() \
				+ "'s offer. " + customer.GetDisplayName() + " reacts to the refusal in a few words and lets it go.")
		EndIf
		SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + " turned down " + customer.GetDisplayName() + "'s offer.", player, customer)
		Debug.Notification("$SNB_PlayerRefused")
		ReleaseTalk()
		ReleaseDeal(slot)
		Return True
	EndIf
	String how = ""
	If answer == 1
		how = " reluctantly"
	EndIf
	SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + how + " accepted " + customer.GetDisplayName() + "'s offer.", player, customer)
	dealStates[slot] = DealAccepted
	PayForDeal(slot)

	String positionTag = AskPosition(slot, answer == 1, reactionOwed)
	If reactionOwed && !positionAsked
		; No position question after all (no tag has a scene, or the choices menu was busy): the
		; customer still answers the acceptance.
		String mood = "willingly"
		If answer == 1
			mood = "reluctantly"
		EndIf
		CustomerReacts(customer, player.GetDisplayName() + " has just " + mood + " accepted " + customer.GetDisplayName() \
			+ "'s offer of " + payment + " gold for the night. " + customer.GetDisplayName() + " reacts to the answer in a few words.")
	EndIf
	If positionTag == "-"
		; Walked away when asked: the deal is off after all.
		ReleaseTalk()
		SkyrimNetApi.RegisterPersistentEvent(player.GetDisplayName() + " changed their mind and left " + customer.GetDisplayName() + ".", player, customer)
		Debug.Notification("$SNB_PlayerRefused")
		ReleaseDeal(slot)
		Return True
	EndIf
	Utility.Wait(1.0)
	If DealAlive(slot, serial)
		PlayerTrace("timing: scene start t=" + Utility.GetCurrentRealTime())
		StartBrothelScene(slot, positionTag)
	Else
		PlayerTrace("stopped: the deal was cleared after accepting")
	EndIf
	ReleaseTalkAfterChoices()
	Return True
EndFunction

; A bed of the current brothel, for telling which positions have bed scenes: the last one a pair
; was given here, else the first the framework classes as a single or double bed in range of the
; player (looked for once per brothel). None when there is none.
ObjectReference sampleBed
Cell sampleBedCell

ObjectReference Function SampleBed()
	If sampleBed && sampleBedCell == brothelCell && sampleBed.GetParentCell() == brothelCell
		Return sampleBed
	EndIf
	sampleBed = None
	sampleBedCell = brothelCell
	Actor player = Game.GetPlayer()
	If !brothelCell || player.GetParentCell() != brothelCell
		Return None
	EndIf
	ObjectReference[] found = PO3_SKSEFunctions.FindAllReferencesOfFormType(player, FormTypeFurniture, BedSearchRadius)
	Int i = 0
	While i < found.Length && !sampleBed
		If found[i].GetParentCell() == brothelCell && BedTypeOf(found[i], useOStim) >= 2
			sampleBed = found[i]
		EndIf
		i += 1
	EndWhile
	Return sampleBed
EndFunction

; Fills offered and intents with up to MaxPositionChoices positions.json tags that have a scene for
; the pair, on bed (None: anywhere), from the random start; returns how many.
Int Function OfferPositions(Actor[] positions, ObjectReference bed, Int start, Int tagCount, String[] offered, String[] intents)
	Int count = 0
	Int i = 0
	While i < tagCount && count < MaxPositionChoices
		Int index = (start + i) % tagCount
		String tag = JsonUtil.StringListGet(PositionsFile, "tags", index)
		If tag != "" && HasScenesFor(positions, tag) && (!bed || HasScenes(positions, tag, 2, bed, useOStim))
			offered[count] = tag
			intents[count] = JsonUtil.StringListGet(PositionsFile, "labels", index)
			If intents[count] == ""
				intents[count] = "ask for " + tag
			EndIf
			count += 1
		EndIf
		i += 1
	EndWhile
	Return count
EndFunction

; The customer asks which position the player wants. Offers up to MaxPositionChoices of the
; positions.json tags that have a scene for this pair, in random order, and "leave it to you".
; Returns the picked tag, "" for the customer's choice (or nothing usable), "-" when the player
; walked away. reactFirst: the customer has not answered the acceptance yet, so his question opens
; with his reaction to it. positionAsked says whether the question was put at all.
Bool positionAsked

; reaction: what to say instead when the customer has not yet answered the player's own offer: he
; says yes and asks in one line (reactFirst is then ignored). When the player is the customer
; (buying a worker), the worker asks instead; "customer" below is then that worker.
String Function AskPosition(Int slot, Bool reluctant, Bool reactFirst = False, String reaction = "")
	Actor player = Game.GetPlayer()
	Actor customer = dealCustomers[slot]
	If customer == player
		customer = dealWorkers[slot]
	EndIf
	Actor[] positions = new Actor[2]
	positions[0] = player
	positions[1] = customer
	positionAsked = False
	Int tagCount = JsonUtil.StringListCount(PositionsFile, "tags")
	If tagCount <= 0
		Return ""
	EndIf
	String[] offered = Utility.CreateStringArray(MaxPositionChoices)
	String[] intents = Utility.CreateStringArray(MaxPositionChoices + 1)
	Int start = Utility.RandomInt(0, tagCount - 1)
	; With bed mode "always" the scene goes to a bed, and a position the bed has no scene for is
	; played off it (see StartBrothelScene): the positions a bed of this brothel has scenes for are
	; offered first, and all of them only when none has.
	Int count = 0
	ObjectReference bed = None
	If GetModSettingInt("iBedMode:General") == 1
		bed = SampleBed()
	EndIf
	If bed
		count = OfferPositions(positions, bed, start, tagCount, offered, intents)
		If GetModSettingBool("bDebugLog:General")
			DebugLog("Positions with a scene on " + bed.GetDisplayName() + " [" + bed.GetFormID() + "]: " + count)
		EndIf
	EndIf
	If count == 0
		count = OfferPositions(positions, None, start, tagCount, offered, intents)
	EndIf
	If count == 0
		Return ""
	EndIf
	intents[count] = "leave the choice to " + customer.GetDisplayName()
	intents = Utility.ResizeStringArray(intents, count + 1)
	String mood = "willingly"
	If reluctant
		mood = "reluctantly"
	EndIf
	String theme = "the customer asks which position " + player.GetDisplayName() + " would like tonight"
	String situation = player.GetDisplayName() + " has just " + mood + " agreed to spend the night with " + customer.GetDisplayName() \
		+ " for gold. Before they go to bed, " + customer.GetDisplayName() + " asks " + player.GetDisplayName() \
		+ " what they would like to do, and keeps it short."
	If reaction != ""
		theme = customer.GetDisplayName() + " says yes to " + player.GetDisplayName() + "'s offer and asks which position they would like tonight"
		situation = reaction
	ElseIf reactFirst
		theme = "the customer reacts to " + player.GetDisplayName() + "'s answer and asks which position they would like tonight"
		situation = player.GetDisplayName() + " has just " + mood + " accepted " + customer.GetDisplayName() \
			+ "'s offer to spend the night together for gold, and " + customer.GetDisplayName() + " has not reacted yet. In one short line, " \
			+ customer.GetDisplayName() + " reacts to the answer and, in the same breath, asks " + player.GetDisplayName() \
			+ " what they would like to do tonight."
	EndIf
	; The scene starts as soon as a position is picked; the customer answers it while it begins.
	Int picked = AskPlayer(customer, theme, situation, intents, ChoicesTagPosition, slot, True, False, "", True)
	positionAsked = picked != ChoiceUnavailable
	If picked == ChoiceLeft
		Return "-"
	ElseIf picked >= 0 && picked < count
		PlayerTrace("position " + offered[picked])
		Return offered[picked]
	EndIf
	Return ""
EndFunction

; ---------------------------------------------------------------------------------------------
; SexLab P+, 1.6x or OStim: each of these goes to the script for the framework in use (see
; DetectFramework)
; ---------------------------------------------------------------------------------------------

; Whether the framework has a scene with this tag for the pair, anywhere (SexLab: with one sex per
; position for a man and a woman; OStim: through positions.json's OStim columns).
Bool Function HasScenesFor(Actor[] positions, String tag)
	If useOStim
		Return skyrimnet_BrothelOS.HasScenesFor(positions, tag, PositionsFile)
	ElseIf !sexLabApi
		Return False
	ElseIf legacySexLab
		Return skyrimnet_BrothelSL16.HasScenesFor(sexLabApi, positions, tag)
	EndIf
	Return skyrimnet_BrothelSLP.HasScenesFor(sexLabApi, positions, tag)
EndFunction

; Whether the framework has a scene with this tag for the pair at center with this furniture
; preference.
Bool Function HasScenes(Actor[] positions, String tag, Int furniturePref, ObjectReference center, Bool ostim)
	If ostim
		Return skyrimnet_BrothelOS.HasScenes(positions, tag, center, PositionsFile)
	ElseIf !sexLabApi
		Return False
	ElseIf legacySexLab
		Return skyrimnet_BrothelSL16.HasScenes(sexLabApi, positions, tag, furniturePref, center)
	EndIf
	Return skyrimnet_BrothelSLP.HasScenes(sexLabApi, positions, tag, furniturePref, center)
EndFunction

Bool Function IsSexLabBed(ObjectReference ref, Bool ostim)
	If ostim
		Return skyrimnet_BrothelOS.BedType(ref) > 0
	ElseIf !sexLabApi
		Return False
	ElseIf legacySexLab
		Return skyrimnet_BrothelSL16.IsSexLabBed(sexLabApi, ref)
	EndIf
	Return skyrimnet_BrothelSLP.IsSexLabBed(sexLabApi, ref)
EndFunction

; Starts one scene for the pair, a fresh random pick of scenes each call, the tag's if it has any.
; Returns the thread's ID, or -1 when the framework refuses (or none is installed).
Int Function StartSceneOnce(Actor[] positions, ObjectReference center, Int furniturePref, String positionTag, Bool ostim)
	If ostim
		Return skyrimnet_BrothelOS.StartScene(positions, center, furniturePref, positionTag, PositionsFile)
	ElseIf !sexLabApi
		Return -1
	ElseIf legacySexLab
		Return skyrimnet_BrothelSL16.StartScene(sexLabApi, positions, center, furniturePref, positionTag, SceneHook)
	EndIf
	Return skyrimnet_BrothelSLP.StartScene(sexLabApi, positions, center, furniturePref, positionTag, SceneHook)
EndFunction

; The customer's own reaction to the player's answer, when the choices menu left it to the brothel.
Function CustomerReacts(Actor customer, String narration)
	SkyrimNetApi.DirectNarration(narration, customer, Game.GetPlayer())
EndFunction

; Tells the customer to make his offer now, in his own words, rather than reporting it as made.
String Function OfferNarration(Actor customer, Actor worker)
	String pronoun = "his"
	If worker.GetActorBase().GetSex() == 1
		pronoun = "her"
	EndIf
	String he = "He"
	String his = "his"
	If customer.GetLeveledActorBase().GetSex() == 1
		he = "She"
		his = "her"
	EndIf
	; The roles are spelled out: left to guess, the LLM once had the customer tell the worker to
	; pay with her body if she had no gold.
	Int payment = GetModSettingInt("iPayment:General")
	Return worker.GetDisplayName() + " sells " + pronoun + " company for gold at this brothel; " + customer.GetDisplayName() \
		+ " is a customer who will pay " + worker.GetDisplayName() + " " + payment + " gold for it. The customer pays; " \
		+ worker.GetDisplayName() + " owes nothing and is the one paid. " + customer.GetDisplayName() + " has walked up to " \
		+ worker.GetDisplayName() + " and wants " + pronoun + " company tonight. " + he + " has not said so yet and now makes the offer in " \
		+ his + " own words, offering " + payment + " gold, then waits for an answer. " + he + " has not paid yet: the gold changes hands " \
		+ "the moment " + worker.GetDisplayName() + " agrees, not before." \
		+ ApproachStyle(customer.GetDisplayName(), "customer") + LevelContext(worker) + AcquaintanceContext(worker, customer)
EndFunction

; Every offer was told the same thing, and came out as the same line ("50 gold for your time"). A
; way of making it is picked from approaches.json (Data/SKSE/Plugins/skyrimnet_Brothel/approaches.json,
; one list for customers, one for workers), never the same one twice in a row.
String Property ApproachesFile = "../skyrimnet_Brothel/approaches.json" AutoReadOnly
Int lastCustomerApproach = -1
Int lastWorkerApproach = -1

String Function ApproachStyle(String speaker, String listKey)
	Int count = JsonUtil.StringListCount(ApproachesFile, listKey)
	If count == 0
		Return ""
	EndIf
	Int last = lastCustomerApproach
	If listKey == "worker"
		last = lastWorkerApproach
	EndIf
	Int index = Utility.RandomInt(0, count - 1)
	If index == last && count > 1
		index = (index + 1) % count
	EndIf
	If listKey == "worker"
		lastWorkerApproach = index
	Else
		lastCustomerApproach = index
	EndIf
	Return " This time " + speaker + " " + JsonUtil.StringListGet(ApproachesFile, listKey, index) \
		+ ". The price can come up anywhere, even last; it is not simply stated as a fixed phrase."
EndFunction

; What the LLM is told about the worker's feelings for the work and about the house, by level.
String Function LevelContext(Actor worker)
	String text = " This brothel is " + BrothelReputation(BrothelLevel()) + "."
	If worker != Game.GetPlayer()
		text += " " + worker.GetDisplayName() + " " + Gendered(WorkerAttitude(WorkerLevel(worker)), worker) + "."
	EndIf
	Return text
EndFunction

Function PlayerTrace(String line)
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Player serving: " + line)
	EndIf
EndFunction

; Bed mode "always": the nearest free bed in the brothel is the scene's centre, which also makes
; SexLab pick bed animations. With no free bed (or bed mode "follow SexLab") the scene starts where
; the worker stands, unless another pair is already there: then at the spot the customer came from.
; positionTag: a SexLab tag the player picked (Player Choices); "" for any scene.
Function StartBrothelScene(Int slot, String positionTag = "")
	; The framework is fixed here: an MCM switch while this runs leaves this scene in it.
	Bool ostim = useOStim
	dealOStim[slot] = ostim
	Actor worker = dealWorkers[slot]
	Actor[] positions = new Actor[2]
	positions[0] = worker
	positions[1] = dealCustomers[slot]
	ObjectReference center = None
	Int furniturePref = 1
	If GetModSettingInt("iBedMode:General") == 1
		; PickBed waits on SexLab partway through, and the bed counts as taken only once it is in
		; dealBeds: two pairs picking at once chose the same bed, and SexLab put the second pair on
		; it too (one of them floating above the bed). One pair picks and claims at a time.
		LockBedPick()
		center = PickBed(worker, positions, ostim)
		; A picked position the bed has no scene for (standing, say) is played off the bed.
		If center && positionTag != "" && !HasScenes(positions, positionTag, 2, center, ostim)
			If GetModSettingBool("bDebugLog:General")
				DebugLog("  no " + positionTag + " scene on " + center.GetDisplayName() + " [" + center.GetFormID() + "]: played off the bed")
			EndIf
			center = None
		EndIf
		dealBeds[slot] = center
		pickingBed = False
		If center
			furniturePref = 2
		Else
			; No free bed for this pair. Allowed furniture, SexLab looks for a bed itself and takes the
			; one another pair is on (its IsBedAvailable says yes to a bed in use).
			furniturePref = 0
		EndIf
	EndIf
	If !center && !ClearOfOtherScenes(worker, slot) && dealSpots[slot]
		center = dealSpots[slot]
	EndIf
	If center
		dealCenters[slot] = center
	Else
		dealCenters[slot] = worker
	EndIf
	; SexLab's automatic free camera starts where the player stands, not where SexLab then moves the
	; pair, so a pair with the player is brought to the scene's place first.
	ReleaseHold(slot) ; SexLab moves the pair itself from here
	Actor player = Game.GetPlayer()
	If !PairReady(positions)
		SceneFailed(slot)
		Return
	EndIf
	If center && (worker == player || positions[1] == player)
		positions[1].MoveTo(center, 40.0, 0.0, 0.0)
		worker.MoveTo(center)
	EndIf
	; SexLab gives up on a scene whose animation the game cannot play (a pack missing from the
	; generated behaviour files): it accepts the scene, then restores the pair a few seconds later
	; with no end hook. Such a scene is tried again, with other scenes, up to SceneAttempts times.
	Int threadID = -1
	Int attempt = 0
	Bool playing = False
	While attempt < SceneAttempts && !playing
		; Checked again before every try: the bed search and the framework's own calls take time,
		; and the player may leave meanwhile.
		If PairReady(positions)
			threadID = StartSceneOnce(positions, center, furniturePref, positionTag, ostim)
		Else
			threadID = -1
		EndIf
		If threadID >= 0
			playing = StillPlaying(positions, ostim)
			If !playing
				EndAbandonedThread(threadID, ostim)
			EndIf
		EndIf
		If GetModSettingBool("bDebugLog:General")
			DebugLog("Scene (" + FrameworkName(ostim) + ") for " + worker.GetDisplayName() + " and " + positions[1].GetDisplayName() \
				+ ", try " + (attempt + 1) + ": started=" + (threadID >= 0) + " playing=" + playing)
		EndIf
		If threadID < 0
			attempt = SceneAttempts
		Else
			attempt += 1
		EndIf
	EndWhile
	If !playing
		threadID = -1
	EndIf
	If threadID < 0
		; A player moved onto the bed would otherwise be left lying there.
		If worker == player || positions[1] == player
			Debug.SendAnimationEvent(player, "IdleForceDefaultState")
			If dealSpots[slot]
				player.MoveTo(dealSpots[slot])
			EndIf
		EndIf
		SceneFailed(slot)
		Return
	EndIf
	dealThreads[slot] = threadID
	dealStates[slot] = DealInScene
	dealStarted[slot] = Utility.GetCurrentRealTime()
	RelockPlayer(slot)
EndFunction

; Whether a scene may start for this pair now: both in the brothel, enabled, alive and loaded, and
; the player there too (the player's own deals have the player in the pair). A scene started just as
; the player walked out, with the customer no longer loaded, crashed the game in OStim's release of
; the actors (GameActor::unlock).
Bool Function PairReady(Actor[] positions)
	If !brothelCell || Game.GetPlayer().GetParentCell() != brothelCell
		Return False
	EndIf
	Int i = 0
	While i < positions.Length
		Actor one = positions[i]
		If !one || one.IsDisabled() || one.IsDead() || !one.Is3DLoaded() || one.GetParentCell() != brothelCell
			Return False
		EndIf
		i += 1
	EndWhile
	Return True
EndFunction

; No scene: the deal is let go (the customer gets the gold back). Told only to a player who is there.
Function SceneFailed(Int slot)
	If brothelCell && Game.GetPlayer().GetParentCell() == brothelCell
		Debug.Notification("$SNB_SceneFailed")
	ElseIf GetModSettingBool("bDebugLog:General")
		DebugLog("Scene not started for " + dealWorkers[slot] + " and " + dealCustomers[slot] + ": the player is not in the brothel")
	EndIf
	ReleaseDeal(slot)
EndFunction

; SexLab P+ holds the player in a scene with SetActorMovement (AI-driven, movement and the like
; disabled), set from the AnimatingFaction rank, and lets go of it when the scene ends. The brothel
; starts the player's scene while the customer is still answering, and by the time he was done the
; player could move again: Space jumped out of the animation, the partner kept playing it. So the
; hold is put back once the scene is confirmed and again once the customer has finished speaking,
; through SexLab's own UpdateAnimatingActorMovement, so its end lets go as usual. P+ only: OStim
; keeps the player's controls itself.
Function RelockPlayer(Int slot)
	Actor player = Game.GetPlayer()
	If slot < 0 || dealOStim[slot] || legacySexLab || !sexLabApi || dealStates[slot] != DealInScene || dealThreads[slot] < 0 \
			|| (dealWorkers[slot] != player && dealCustomers[slot] != player)
		Return
	EndIf
	If skyrimnet_BrothelSLP.HoldPlayer(sexLabApi, dealThreads[slot], player)
		PlayerTrace("scene hold put back on the player")
	EndIf
EndFunction

Function RelockPlayerScenes()
	Int i = 0
	While i < DealSlots
		RelockPlayer(i)
		i += 1
	EndWhile
EndFunction

Int Property SceneAttempts = 3 AutoReadOnly
; How long after the start a scene must still be running to count as playing, and how many more
; times, how far apart, it is looked at again.
Float Property SceneCheckSeconds = 6.0 AutoReadOnly
Int Property SceneConfirmChecks = 2 AutoReadOnly
Float Property SceneConfirmSeconds = 3.0 AutoReadOnly

; A scene SexLab P+ cannot play (its animation file missing) has both actors marked active for a
; few more seconds while it restores them: one look at six seconds took such a scene for playing.
; So it must still hold the pair at every look.
; A scene SexLab accepted but never played may leave its thread behind, still "animating" with
; no scene in it: it never sends AnimationEnd, so other mods that follow running scenes (SkyrimNet
; SexLab polls each one) keep working on it, and their errors and queued updates pile up until
; Papyrus falls behind. Such a thread is ended here: one still animating sends AnimationEnd as a
; normal end would; one still being set up is reset. An ended or free thread is left alone. Under
; OStim a thread still running without the pair in it is stopped.
Function EndAbandonedThread(Int threadID, Bool ostim)
	String threadState = ""
	If ostim
		If skyrimnet_BrothelOS.EndIfStuck(threadID)
			threadState = "running"
		EndIf
	ElseIf sexLabApi
		threadState = skyrimnet_BrothelSL.EndIfStuck(sexLabApi, threadID)
	EndIf
	If threadState != "" && GetModSettingBool("bDebugLog:General")
		DebugLog("Scene thread " + threadID + " never played (state " + threadState + "): ended")
	EndIf
EndFunction

Bool Function StillPlaying(Actor[] positions, Bool ostim)
	Utility.Wait(SceneCheckSeconds)
	Int check = 0
	While check <= SceneConfirmChecks
		If !InSceneOf(ostim, positions[0]) && !InSceneOf(ostim, positions[1])
			Return False
		EndIf
		If check < SceneConfirmChecks
			Utility.Wait(SceneConfirmSeconds)
		EndIf
		check += 1
	EndWhile
	Return True
EndFunction

; "<customer> is approaching <worker>." Translation files cannot hold a sentence with names in it,
; and alias text replacement in the message showed "[...]" in play, so the words around the names
; come from SKSE/Plugins/skyrimnet_Brothel/strings.json, which a translation mod replaces.
Function AnnounceApproach(Actor customer, Actor worker)
	String text
	If worker == Game.GetPlayer()
		text = Phrase("approachYouBefore", "") + customer.GetDisplayName() + Phrase("approachYouAfter", " is approaching you.")
	Else
		text = Phrase("approachBefore", "") + customer.GetDisplayName() + Phrase("approachBetween", " is approaching ") \
			+ worker.GetDisplayName() + Phrase("approachAfter", ".")
	EndIf
	Debug.Notification(text)
EndFunction

; A phrase from strings.json (Data/SKSE/Plugins/skyrimnet_Brothel/strings.json), or the English
; fallback when the file or the key is missing. PapyrusUtil looks keys up in lower case, so the
; file's keys must be all lower case ("recruittopic"); a key with capitals is never found.
String Function Phrase(String phraseKey, String fallback)
	Return JsonUtil.GetStringValue(StringsFile, phraseKey, fallback)
EndFunction

Function Notify(String msgKey, Bool quiet)
	If !quiet
		Debug.Notification(msgKey)
	EndIf
EndFunction

; Called by the player alias's timer when automatic serving is on: starts one more pair if the
; MCM's limit allows. Players are never served automatically; only workers are.
Function AutoServe()
	If !brothelCell || Utility.IsInMenuMode() || Game.GetPlayer().GetParentCell() != brothelCell
		Return
	EndIf
	If WorkerDealCount() < MaxConcurrent()
		ServeCustomer(True)
	EndIf
EndFunction

Bool Function AutoServeEnabled()
	Return GetModSettingBool("bAutoServe:General")
EndFunction

Float Function AutoServeInterval()
	Int seconds = GetModSettingInt("iAutoInterval:General")
	If seconds < 10
		seconds = 10
	EndIf
	Return seconds as Float
EndFunction

; ---------------------------------------------------------------------------------------------
; Keeping the peace
; ---------------------------------------------------------------------------------------------

Bool Function HasBrothel()
	Return brothelCell != None
EndFunction

Bool Function PlayerInBrothel()
	Return brothelCell && Game.GetPlayer().GetParentCell() == brothelCell
EndFunction

; Customers do not fight in the brothel. A stray hit (a customer walking into a scene's place, a
; misplaced swing) set the player's followers on one and left him hostile to the player for good.
; Run every few seconds while the player is in the brothel (player alias): any customer there who
; is fighting, or hostile to the player, is calmed down, and so is everyone fighting him. His deal
; is left alone.
Function KeepPeace()
	If !PlayerInBrothel()
		Return
	EndIf
	Actor player = Game.GetPlayer()
	Int i = 0
	While i < customers.Length + MaxVisitors + DealSlots
		Actor candidate = None
		If i < customers.Length
			candidate = customers[i]
		ElseIf i < customers.Length + MaxVisitors
			candidate = visitors[i - customers.Length]
		Else
			candidate = dealCustomers[i - customers.Length - MaxVisitors]
		EndIf
		If candidate && candidate != player && !candidate.IsDead() && candidate.GetParentCell() == brothelCell \
				&& (candidate.IsInCombat() || candidate.IsHostileToActor(player))
			MakePeace(candidate)
		EndIf
		i += 1
	EndWhile
EndFunction

; Stops the customer's fight and his hostility, and the fight of everyone in the brothel who has
; him as their target (the player, workers, the owner, followers).
Function MakePeace(Actor customer)
	Actor player = Game.GetPlayer()
	customer.StopCombat()
	customer.StopCombatAlarm()
	Actor[] nearby = MiscUtil.ScanCellNPCs(customer, 0.0, None, True)
	Int i = 0
	While i < nearby.Length
		If nearby[i] && nearby[i] != customer && nearby[i].GetCombatTarget() == customer
			nearby[i].StopCombat()
		EndIf
		i += 1
	EndWhile
	If player.GetCombatTarget() == customer
		player.StopCombat()
	EndIf
	player.StopCombatAlarm()
	customer.EvaluatePackage()
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Peace: " + customer.GetDisplayName() + " stopped fighting (still hostile to the player: " + customer.IsHostileToActor(player) + ")")
	EndIf
EndFunction

; Sends the customer to the worker with a travel package, giving him at most 20 seconds before he
; is moved next to her. PathToReference is not used: it never returns for a customer who cannot
; path, for example one sitting in a chair. The package stays on until the deal is done (see
; KeepClose) and the worker, unless it is the player, stands still meanwhile, so the two talk face
; to face instead of wandering off.
; Also the other way round: ApproachWorker(worker, customer) sends a soliciting worker to the
; customer, who then stands still.
Function ApproachWorker(Actor customer, Actor worker)
	HoldStill(worker)
	StorageUtil.SetIntValue(customer, WalkerKey, 1)
	WalkTo(customer, worker)
	; A walker caught on a door frame or furniture never arrives: once he has stopped getting closer
	; for ApproachStuckSeconds (or ApproachTimeoutSeconds have passed), he is placed in front of the
	; other one.
	Float waited = 0.0
	Float stuckFor = 0.0
	Float closest = customer.GetDistance(worker)
	While waited < ApproachTimeoutSeconds && stuckFor < ApproachStuckSeconds && customer.GetDistance(worker) > TalkDistance
		Utility.Wait(0.5)
		waited += 0.5
		HoldStill(worker)
		Float distance = customer.GetDistance(worker)
		If distance < closest - 20.0
			closest = distance
			stuckFor = 0.0
		Else
			stuckFor += 0.5
		EndIf
	EndWhile
	If customer.GetDistance(worker) > TalkDistance + 50.0
		Float angle = worker.GetAngleZ()
		customer.MoveTo(worker, 150.0 * Math.Sin(angle), 150.0 * Math.Cos(angle), 0.0)
	EndIf
	; In earshot: he stops where he is. Before 0.4.8 the walk stayed on for the whole talk, so he kept
	; pressing up to her (and was sent again every half second), and the two never settled.
	StopWalking(customer, worker)
EndFunction

; Who walked over in a deal (the customer, or a soliciting worker), kept on them until the deal ends.
String Property WalkerKey = "SNB_Walker" AutoReadOnly

Function WalkTo(Actor walker, Actor target)
	walker.SetDontMove(False)
	StorageUtil.UnsetIntValue(walker, HeldKey)
	PO3_SKSEFunctions.SetLinkedRef(walker, target, TalkLink())
	ActorUtil.AddPackageOverride(walker, TravelPackage(), 100)
	walker.EvaluatePackage()
	StorageUtil.SetIntValue(walker, WalkingKey, 1)
EndFunction

Function StopWalking(Actor walker, Actor target)
	ActorUtil.RemovePackageOverride(walker, TravelPackage())
	walker.EvaluatePackage()
	FaceTowards(walker, target)
	HoldStill(walker)
	StorageUtil.UnsetIntValue(walker, WalkingKey)
EndFunction

; Turns the walker to face the other one. Stopping mid-stride left them facing the way they had been
; walking, and MoveTo (the stuck fallback) gives the target's own heading, so the customer stood
; with his back to the worker while making his offer. Not for one sitting, nor for the player.
Function FaceTowards(Actor one, Actor other)
	If !one || !other || one == Game.GetPlayer() || one.GetSitState() != 0
		Return
	EndIf
	one.SetAngle(0.0, 0.0, one.GetAngleZ() + one.GetHeadingAngle(other))
EndFunction

; Keeps one of the pair where they are while they talk, but only once they stand: one sitting in a
; chair (or on a bed) is left sitting, and one getting up or sitting down is let finish. Freezing
; someone halfway out of a chair left them floating in the air (seen in 0.4.7). Called again every
; half second (ApproachWorker, KeepClose), so one who stands up later is held then.
Function HoldStill(Actor one)
	If !one || one == Game.GetPlayer() || StorageUtil.GetIntValue(one, HeldKey) == 1 || one.GetSitState() != 0
		Return
	EndIf
	one.SetDontMove(True)
	StorageUtil.SetIntValue(one, HeldKey, 1)
EndFunction

String Property HeldKey = "SNB_Held" AutoReadOnly

; Set while the walker is on the way (ApproachWorker, or KeepClose sending them back).
String Property WalkingKey = "SNB_Walking" AutoReadOnly

; While the pair talks: the one who walked over walks back only if they have drifted out of earshot,
; and stops again once back in it. Called every half second, so it does nothing in between.
Function KeepClose(Int slot)
	If slot < 0
		Return
	EndIf
	Actor customer = dealCustomers[slot]
	Actor worker = dealWorkers[slot]
	If !customer || !worker
		Return
	EndIf
	Actor walker = customer
	Actor target = worker
	If StorageUtil.GetIntValue(worker, WalkerKey) == 1
		walker = worker
		target = customer
	EndIf
	If walker == Game.GetPlayer()
		Return
	EndIf
	HoldStill(target)
	Float distance = walker.GetDistance(target)
	Bool walking = StorageUtil.GetIntValue(walker, WalkingKey) == 1
	If !walking
		HoldStill(walker)
	EndIf
	If !walking && distance > DriftDistance
		WalkTo(walker, target)
	ElseIf walking && distance <= TalkDistance
		StopWalking(walker, target)
	EndIf
EndFunction

; Lets the pair move freely again. Either may have walked over (ApproachWorker either way round), so
; both lose the travel package and both may move again.
Function ReleaseHold(Int slot)
	Actor player = Game.GetPlayer()
	Actor[] pair = new Actor[2]
	pair[0] = dealCustomers[slot]
	pair[1] = dealWorkers[slot]
	Int i = 0
	While i < 2
		Actor one = pair[i]
		If one && one != player
			StorageUtil.UnsetIntValue(one, WalkerKey)
			StorageUtil.UnsetIntValue(one, WalkingKey)
			StorageUtil.UnsetIntValue(one, HeldKey)
			ActorUtil.RemovePackageOverride(one, TravelPackage())
			PO3_SKSEFunctions.SetLinkedRef(one, None, TalkLink())
			one.SetDontMove(False)
			one.EvaluatePackage()
		EndIf
		i += 1
	EndWhile
EndFunction

Package Function TravelPackage()
	Return Game.GetFormFromFile(0x0235E0, "Skyrim.esm") as Package ; defaultTravelToLinkCustom01
EndFunction

Keyword Function TalkLink()
	Return Game.GetFormFromFile(0x05D5E6, "Skyrim.esm") as Keyword   ; LinkCustom01
EndFunction

; Offers are talked through one pair at a time: the end of a conversation is judged from
; SkyrimNet's speech queue, which every pair shares, so two pairs talking at once would each take
; the other's silence for their own and start their scene before their own exchange. Scenes still
; run side by side. Waits for the turn; false if the deal was cleared meanwhile. A turn held for
; over TalkTurnTimeoutSeconds is taken over.
; The player goes first: while the player waits for the turn, or holds it, no worker, owner or chat
; starts talking (the player's deal waited out every worker's offer, half a minute in a busy brothel).
Bool Function AcquireTalk(Int slot, Int serial)
	Actor player = Game.GetPlayer()
	Bool forPlayer = dealWorkers[slot] == player || dealCustomers[slot] == player
	If forPlayer
		PlayerWantsTalk()
	EndIf
	While DealAlive(slot, serial)
		; The time is read first: a call to another script lets other threads in, and one coming in
		; between "talking = True" and its time took the turn as held too long and talked over it.
		Float now = Utility.GetCurrentRealTime()
		If !TurnTaken(now, forPlayer)
			talking = True
			talkingSince = now
			playerHoldsTalk = forPlayer
			If forPlayer
				playerWantsTalk = False
			EndIf
			Return True
		EndIf
		KeepClose(slot)
		Utility.Wait(0.5)
	EndWhile
	If forPlayer
		playerWantsTalk = False
	EndIf
	Return False
EndFunction

Bool playerWantsTalk
Float playerWantsSince
Bool playerHoldsTalk

Function PlayerWantsTalk()
	playerWantsSince = Utility.GetCurrentRealTime()
	playerWantsTalk = True
EndFunction

; Whether someone else has the turn at now, or (for anyone but the player) the player is waiting for it.
Bool Function TurnTaken(Float now, Bool forPlayer)
	If !forPlayer && playerWantsTalk && now - playerWantsSince <= PlayerWaitTimeoutSeconds
		Return True
	EndIf
	If !talking
		Return False
	EndIf
	If playerHoldsTalk
		Return now - talkingSince <= PlayerTalkTimeoutSeconds
	EndIf
	Return now - talkingSince <= TalkTurnTimeoutSeconds
EndFunction

Function ReleaseTalk()
	talking = False
	playerHoldsTalk = False
EndFunction

; Returns once a line has played since the offer (startedAt, real time) and nothing more is queued
; or playing for two seconds; gives up 45 seconds after the offer. A silent queue on its own is not
; enough: right after the offer the LLM is still writing the line and nothing is queued yet. The
; queue is SkyrimNet's, shared by every pair, so a busy brothel waits for the others' lines too.
Function WaitForSpeech(Float startedAt, Int slot)
	While Utility.GetCurrentRealTime() - startedAt < 45.0
		Int silentMs = SkyrimNetApi.GetTimeSinceLastAudioEnded()
		Float sinceOfferMs = (Utility.GetCurrentRealTime() - startedAt) * 1000.0
		If silentMs > 0 && silentMs < sinceOfferMs && silentMs >= 2000 && SkyrimNetApi.GetSpeechQueueSize() == 0
			Return
		EndIf
		KeepClose(slot)
		Utility.Wait(0.5)
	EndWhile
EndFunction

; A free worker in the brothel, at random; withPlayer: the player too, when the player works.
; minLevel: only workers of at least this level (the low ones do not invite customers).
; Debug log: why each registered worker was passed over when none was free.
Function LogWorkersNotFree()
	DebugLog("No free worker (" + workerCount + " registered, " + WorkerDealCount() + " deals open):")
	Int i = 0
	While i < workerCount
		Actor worker = workers[i]
		String why = "free?"
		If !worker
			why = "empty place"
		ElseIf worker.IsDead()
			why = "dead"
		ElseIf worker.GetParentCell() != brothelCell
			why = "not in the brothel"
		Else
			Int slot = 0
			While slot < DealSlots && why == "free?"
				If dealStates[slot] != DealFree && (dealWorkers[slot] == worker || dealCustomers[slot] == worker)
					why = "in deal " + slot + " (state " + dealStates[slot] + ", " \
						+ ((Utility.GetCurrentRealTime() - dealStarted[slot]) as Int) + " s)"
				EndIf
				slot += 1
			EndWhile
			If why == "free?" && InScene(worker)
				why = "in a SexLab scene"
			EndIf
		EndIf
		String name = "None"
		If worker
			name = worker.GetDisplayName()
		EndIf
		DebugLog("  " + name + ": " + why)
		i += 1
	EndWhile
EndFunction

Actor Function PickWorker(Bool withPlayer = False, Int minLevel = 0)
	Actor[] present = new Actor[65]
	Int count = 0
	Int last = workerCount - 1
	If withPlayer
		last = workerCount
	EndIf
	Int i = 0
	While i <= last
		Actor candidate = StaffAt(i)
		If candidate && !candidate.IsDead() && candidate.GetParentCell() == brothelCell \
				&& !IsInDeal(candidate) && !InScene(candidate) && (minLevel <= 1 || WorkerLevel(candidate) >= minLevel)
			present[count] = candidate
			count += 1
		EndIf
		i += 1
	EndWhile
	If count == 0
		Return None
	EndIf
	Return present[Utility.RandomInt(0, count - 1)]
EndFunction

; The free customer nearest to this worker: one of the brothel's own customers, or, with "Local
; customers" on, any other adult NPC in the brothel who is not a registered worker.
Actor Function PickCustomer(Actor worker)
	Actor[] present = new Actor[128]
	Int count = 0
	Int i = 0
	While i < customers.Length
		If IsFreeCustomer(customers[i], worker)
			present[count] = customers[i]
			count += 1
		EndIf
		i += 1
	EndWhile
	; Townsfolk who came to the brothel are customers whether or not "Local customers" is on.
	i = 0
	While i < MaxVisitors
		If visitors[i] && visitorStates[i] == VisitorInside && IsFreeCustomer(visitors[i], worker)
			present[count] = visitors[i]
			count += 1
		EndIf
		i += 1
	EndWhile
	; Your followers came with you, not for the brothel: they are picked only while the MCM's
	; "Followers can be customers" is on.
	If GetModSettingBool("bLocalCustomers:General")
		Actor player = Game.GetPlayer()
		Bool followersToo = GetModSettingBool("bFollowerCustomers:General")
		Actor[] nearby = MiscUtil.ScanCellNPCs(player, 0.0, None, True)
		i = 0
		While i < nearby.Length && count < present.Length
			Actor candidate = nearby[i]
			If candidate != player && customers.Find(candidate) < 0 && workers.Find(candidate) < 0 && visitors.Find(candidate) < 0 \
					&& !candidate.IsChild() && IsPerson(candidate) && !candidate.IsHostileToActor(player) && (followersToo || !IsFollower(candidate)) \
					&& IsFreeCustomer(candidate, worker)
				present[count] = candidate
				count += 1
			EndIf
			i += 1
		EndWhile
	EndIf
	; Someone the worker knows (a friend, a lover, a regular...) comes first, the nearest of them;
	; then the nearest of all.
	Actor nearest = None
	Float nearestDistance = 0.0
	Actor nearestKnown = None
	Float nearestKnownDistance = 0.0
	i = 0
	While i < count
		Float distance = present[i].GetDistance(worker)
		If !nearest || distance < nearestDistance
			nearest = present[i]
			nearestDistance = distance
		EndIf
		If (!nearestKnown || distance < nearestKnownDistance) && Acquainted(worker, present[i])
			nearestKnown = present[i]
			nearestKnownDistance = distance
		EndIf
		i += 1
	EndWhile
	If nearestKnown
		Return nearestKnown
	EndIf
	Return nearest
EndFunction

; With "Allow same-sex" off (MCM), a customer must be of the other sex from the worker (or player).
Bool Function IsFreeCustomer(Actor candidate, Actor worker)
	; The cell scan also returns NPCs placed there but disabled, or not loaded, until some quest needs
	; them; SexLab cannot use them.
	; A registered worker is never a customer, even one who was in the town's pool before she was
	; registered.
	If !candidate || candidate == worker || candidate == brothelOwner || IsBanned(candidate) || workers.Find(candidate) >= 0 \
			|| candidate.IsDisabled() || !candidate.Is3DLoaded() \
			|| candidate.IsDead() || candidate.IsInCombat() \
			|| candidate.GetParentCell() != brothelCell || IsInDeal(candidate) || InScene(candidate)
		Return False
	EndIf
	If !GetModSettingBool("bAllowSameSex:General") \
			&& candidate.GetLeveledActorBase().GetSex() == worker.GetLeveledActorBase().GetSex()
		Return False
	EndIf
	; Family never do business together; the relative only reacts at seeing the worker here.
	If FamilyOf(worker, candidate) != ""
		NoteFamily(worker, candidate, False)
		Return False
	EndIf
	Return True
EndFunction

; ---------------------------------------------------------------------------------------------
; Acquaintances and family
; ---------------------------------------------------------------------------------------------

; Family pairs from Skyrim, its DLC and the Unofficial Patch (parents and children, siblings,
; spouses, in-laws...), made from the game's relationship records, which Papyrus cannot read:
; "<npc>|<relative>" -> what the relative is to the npc ("sibling", "parent"...).
String Property FamiliesFile = "../skyrimnet_Brothel/families.json" AutoReadOnly
Float Property FamilyReactDistance = 1500.0 AutoReadOnly

; The key families.json uses for an NPC ("0:78721": the plugin's code, then the FormID within it),
; "" for an NPC from any other plugin, or made up by a leveled list.
String Function NpcKey(Actor akActor)
	ActorBase base = akActor.GetActorBase()
	If !base
		Return ""
	EndIf
	Int id = base.GetFormID()
	Int index
	Int local
	If id >= 0
		index = id / 0x1000000
		local = id % 0x1000000
	Else
		; Load order index 0x80 and up comes out negative.
		Int unsigned = id + 0x7FFFFFFF + 1
		index = 0x80 + unsigned / 0x1000000
		local = unsigned % 0x1000000
	EndIf
	If index >= 0xFE
		Return ""
	EndIf
	String code = PluginCode(Game.GetModName(index))
	If code == ""
		Return ""
	EndIf
	Return code + ":" + local
EndFunction

; families.json names plugins by number, so case can not get in the way of a key.
String Function PluginCode(String plugin)
	If plugin == "Skyrim.esm"
		Return "0"
	ElseIf plugin == "Update.esm"
		Return "1"
	ElseIf plugin == "Dawnguard.esm"
		Return "2"
	ElseIf plugin == "HearthFires.esm"
		Return "3"
	ElseIf plugin == "Dragonborn.esm"
		Return "4"
	ElseIf plugin == "unofficial skyrim special edition patch.esp"
		Return "5"
	EndIf
	Return ""
EndFunction

; What relative is to npc in the family ("sibling", "parent", "spouse"...), or "" when not family.
String Function FamilyOf(Actor npc, Actor relative)
	If !npc || !relative
		Return ""
	EndIf
	String a = NpcKey(npc)
	If a == ""
		Return ""
	EndIf
	String b = NpcKey(relative)
	If b == ""
		Return ""
	EndIf
	Return JsonUtil.GetStringValue(FamiliesFile, a + "|" + b, "")
EndFunction

; Whether worker and other know each other: a relationship in the game (friends, lovers, rivals...;
; family is kept apart before this), or other has been with worker here before.
Bool Function Acquainted(Actor worker, Actor other)
	Return worker.GetRelationshipRank(other) != 0 || StorageUtil.FormListHas(worker, "SNB_Regulars", other)
EndFunction

; How worker and other know each other, for a narration, or "".
String Function AcquaintanceContext(Actor worker, Actor other)
	String w = worker.GetDisplayName()
	String o = other.GetDisplayName()
	Int rank = worker.GetRelationshipRank(other)
	String bond = ""
	If rank >= 4
		bond = "lover"
	ElseIf rank == 3
		bond = "ally"
	ElseIf rank == 2
		bond = "close friend"
	ElseIf rank == 1
		bond = "friend"
	ElseIf rank == -1
		bond = "rival"
	ElseIf rank <= -2
		bond = "enemy"
	EndIf
	Bool regular = StorageUtil.FormListHas(worker, "SNB_Regulars", other)
	If bond == "" && !regular
		Return ""
	EndIf
	String text = " " + w + " and " + o + " already know each other: " + o + " is "
	If bond != ""
		text += w + "'s " + bond
		If regular
			text += ", and "
		EndIf
	EndIf
	If regular
		text += "a regular who has been with " + w + " here before"
	EndIf
	Return text + ". It shows in how they talk to each other."
EndFunction

; Remembers that customer has been with worker, for AcquaintanceContext and PickCustomer.
Function AddRegular(Actor worker, Actor customer)
	If worker && customer
		StorageUtil.FormListAdd(worker, "SNB_Regulars", customer, False)
	EndIf
EndFunction

; A relative of a worker seen in the brothel: the relative reacts at finding the worker here, once a
; game day for each pair, in the talk turn (FamilyReacts, on its own thread). anywhere: the relative
; has just come in, so the distance does not matter.
Actor familyRelative
Actor familyWorker

Function NoteFamily(Actor worker, Actor relative, Bool anywhere)
	If familyRelative || worker == Game.GetPlayer() || (!anywhere && relative.GetDistance(worker) > FamilyReactDistance)
		Return
	EndIf
	If Utility.GetCurrentGameTime() - StorageUtil.GetFloatValue(worker, "SNB_FamilySeen_" + NpcKey(relative), -10.0) < 1.0
		Return
	EndIf
	familyRelative = relative
	familyWorker = worker
	SendModEvent("skyrimnet_Brothel_FamilyReact")
EndFunction

Event OnFamilyReact(String eventName, String strArg, Float numArg, Form sender)
	Actor relative = familyRelative
	Actor worker = familyWorker
	If relative && worker
		FamilyReacts(relative, worker)
	EndIf
	familyRelative = None
	familyWorker = None
EndEvent

Function FamilyReacts(Actor relative, Actor worker)
	Float waited = 0.0
	While waited < 30.0 && TurnTaken(Utility.GetCurrentRealTime(), False)
		Utility.Wait(1.0)
		waited += 1.0
	EndWhile
	Float startedAt = Utility.GetCurrentRealTime()
	If TurnTaken(startedAt, False) || relative.IsDead() || worker.IsDead() || relative.GetParentCell() != brothelCell
		Return
	EndIf
	talking = True
	talkingSince = startedAt
	StorageUtil.SetFloatValue(worker, "SNB_FamilySeen_" + NpcKey(relative), Utility.GetCurrentGameTime())
	String r = relative.GetDisplayName()
	String w = worker.GetDisplayName()
	SkyrimNetApi.DirectNarration(r + " has just recognised " + w + " in the brothel and realises " + w + Gendered(" works here, selling {his} company for gold. ", worker) \
		+ w + " is " + r + "'s " + FamilyOf(relative, worker) + ". " + r + " reacts on the spot, shocked, in a line or two (something like \"Why are you here...?\"), and " \
		+ w + " answers. Family would never do business with each other here.", relative, worker)
	WaitForSpeech(startedAt, -1)
	ReleaseTalk()
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Family: " + r + " found " + w + " (" + FamilyOf(relative, worker) + ")")
	EndIf
EndFunction

; A townsperson who has just come in may be a worker's relative.
Function CheckFamilyOnArrival(Actor visitor)
	Int i = 0
	While i < workerCount
		If workers[i] && workers[i].GetParentCell() == brothelCell && FamilyOf(workers[i], visitor) != ""
			NoteFamily(workers[i], visitor, True)
			Return
		EndIf
		i += 1
	EndWhile
EndFunction

; The customer pays the moment the offer is accepted, and SkyrimNet is told so: paid only after the
; scene, the worker went on to say she had not been paid while the customer said he had, and later
; pairs copied the quarrel from SkyrimNet's history. The owner (MCM) takes their share; a worker
; who owns the brothel keeps it all. Once per deal.
Function PayForDeal(Int slot)
	If dealPaid[slot]
		Return
	EndIf
	dealPaid[slot] = True
	Actor worker = dealWorkers[slot]
	Actor customer = dealCustomers[slot]
	Int payment = GetModSettingInt("iPayment:General")
	If payment <= 0 || !worker || !customer
		Return
	EndIf
	Int ownerCut = 0
	If brothelOwner && brothelOwner != worker && !brothelOwner.IsDead()
		ownerCut = payment * GetModSettingInt("iOwnerShare:General") / 100
	EndIf
	Form gold = Game.GetFormFromFile(0x00000F, "Skyrim.esm")
	; The player buying a worker pays out of their own purse; a customer NPC's gold is not tracked.
	If customer == Game.GetPlayer()
		customer.RemoveItem(gold, payment, True)
	EndIf
	If payment - ownerCut > 0
		worker.AddItem(gold, payment - ownerCut, True)
	EndIf
	dealPaidWorker[slot] = payment - ownerCut
	AddEarnings(worker, payment)
	AddRegular(worker, customer)
	SkyrimNetApi.RegisterPersistentEvent(customer.GetDisplayName() + " handed " + worker.GetDisplayName() + " " + payment \
		+ " gold for the night, up front, the moment the offer was accepted. The night is paid for in full.", customer, worker)
	If ownerCut > 0
		brothelOwner.AddItem(gold, ownerCut, True)
		dealPaidOwner[slot] = ownerCut
		StorageUtil.AdjustIntValue(brothelOwner, "SNB_HouseTake", ownerCut)
		SkyrimNetApi.RegisterPersistentEvent(brothelOwner.GetDisplayName() + ", who runs the brothel, took " + ownerCut \
			+ " gold of it as the house's share.", brothelOwner, worker)
		If brothelOwner == Game.GetPlayer()
			Debug.Notification(Phrase("ownerCutBefore", "The house's share: ") + ownerCut + Phrase("ownerCutAfter", " gold."))
		EndIf
	EndIf
	Debug.Notification("$SNB_Paid")
EndFunction

; The deal fell through before its scene: the worker and the owner give the gold back.
Function RefundDeal(Actor worker, Actor customer, Int paidWorker, Int paidOwner)
	Form gold = Game.GetFormFromFile(0x00000F, "Skyrim.esm")
	If worker && paidWorker > 0
		worker.RemoveItem(gold, paidWorker, True)
	EndIf
	AddEarnings(worker, -(paidWorker + paidOwner))
	If brothelOwner && paidOwner > 0
		brothelOwner.RemoveItem(gold, paidOwner, True)
		StorageUtil.AdjustIntValue(brothelOwner, "SNB_HouseTake", -paidOwner)
	EndIf
	If customer && customer == Game.GetPlayer() && paidWorker + paidOwner > 0
		customer.AddItem(gold, paidWorker + paidOwner, True)
	EndIf
	If worker && customer && paidWorker + paidOwner > 0
		SkyrimNetApi.RegisterPersistentEvent("The night between " + worker.GetDisplayName() + " and " + customer.GetDisplayName() 			+ " fell through, so " + customer.GetDisplayName() + " got the gold back.", worker, customer)
	EndIf
EndFunction

; ---------------------------------------------------------------------------------------------
; Levels
; ---------------------------------------------------------------------------------------------

; The brothel and each worker have a level from 1 to MaxLevel, from the gold customers have paid:
; all the workers' together for the brothel, her own for a worker, one level per the MCM's gold
; step. A worker's level sets how she feels about the work, from loathing it to loving it, and
; that goes into what the LLM is told about her (WorkerAttitude); she invites customers herself
; only from SolicitMinLevel. The brothel's level is its reputation (BrothelReputation).

Int Property MaxLevel = 10 AutoReadOnly
Int Property SolicitMinLevel = 5 AutoReadOnly

; Gold customers have paid at this brothel in all (before the owner's share).
Int brothelGross

Int Function BrothelLevelStep()
	Int step = GetModSettingInt("iBrothelLevelGold:General")
	If step < 1
		step = 1
	EndIf
	Return step
EndFunction

Int Function WorkerLevelStep()
	Int step = GetModSettingInt("iWorkerLevelGold:General")
	If step < 1
		step = 1
	EndIf
	Return step
EndFunction

Int Function LevelFor(Int gold, Int step)
	Int level = 1 + gold / step
	If level > MaxLevel
		Return MaxLevel
	EndIf
	Return level
EndFunction

; Gold still needed for the next level; 0 at the top.
Int Function GoldToNext(Int gold, Int step)
	Int level = LevelFor(gold, step)
	If level >= MaxLevel
		Return 0
	EndIf
	Return step * level - gold
EndFunction

; What customers have paid this worker in all. Saves from before levels kept only what she kept
; after the owner's share (SNB_Earned), which stands in once.
Int Function WorkerGross(Actor worker)
	Int gross = StorageUtil.GetIntValue(worker, "SNB_Gross", -1)
	If gross < 0
		gross = StorageUtil.GetIntValue(worker, "SNB_Earned", 0)
		StorageUtil.SetIntValue(worker, "SNB_Gross", gross)
	EndIf
	Return gross
EndFunction

Int Function WorkerLevel(Actor worker)
	Return LevelFor(WorkerGross(worker), WorkerLevelStep())
EndFunction

Int Function BrothelLevel()
	Return LevelFor(brothelGross, BrothelLevelStep())
EndFunction

; Saves from before levels: the brothel's total starts from what its workers have been paid.
Function SyncBrothelGross()
	; Once only: a new brothel (there can be several now) starts from nothing.
	If brothelGrossSynced
		Return
	EndIf
	brothelGrossSynced = True
	If brothelGross > 0
		Return
	EndIf
	Int i = 0
	While i <= workerCount
		Actor worker = StaffAt(i)
		If worker
			brothelGross += WorkerGross(worker)
		EndIf
		i += 1
	EndWhile
EndFunction

; A payment (or, negative, a refund) to this worker: adds to her total and the brothel's, and
; announces any level gained.
Function AddEarnings(Actor worker, Int amount)
	If !worker || amount == 0
		Return
	EndIf
	Int oldWorker = WorkerLevel(worker)
	Int oldBrothel = BrothelLevel()
	Int gross = WorkerGross(worker) + amount
	If gross < 0
		gross = 0
	EndIf
	StorageUtil.SetIntValue(worker, "SNB_Gross", gross)
	brothelGross += amount
	If brothelGross < 0
		brothelGross = 0
	EndIf
	Int newWorker = WorkerLevel(worker)
	If newWorker > oldWorker
		Debug.Notification(Phrase("workerLevelBefore", "") + worker.GetDisplayName() + Phrase("workerLevelMid", " is now level ") \
			+ newWorker + Phrase("workerLevelAfter", " as a worker."))
		If worker != Game.GetPlayer()
			SkyrimNetApi.RegisterPersistentEvent(worker.GetDisplayName() + Gendered(" has grown into {his} work at the brothel: {he} " \
				+ WorkerAttitude(newWorker) + ".", worker), worker, None)
		EndIf
	EndIf
	If BrothelLevel() > oldBrothel
		Debug.Notification(Phrase("brothelLevelBefore", "The brothel is now level ") + BrothelLevel() + Phrase("brothelLevelAfter", "."))
		SkyrimNetApi.RegisterPersistentEvent("Word of the brothel has spread: it is now " + BrothelReputation(BrothelLevel()) + ".", Game.GetPlayer(), None)
	EndIf
EndFunction

; How a worker of this level feels about the work, said of them with Gendered's tokens ("{he} ..."):
; a gradation from loathing it at 1 to loving it at 10.
String Function WorkerAttitude(Int level)
	If level <= 1
		Return "hates this work and does it only because {he} has no other choice; {he} is ashamed, stiff and close to tears with every customer"
	ElseIf level == 2
		Return "is deeply unwilling; {he} goes through with it grudgingly, avoiding the customer's eyes"
	ElseIf level == 3
		Return "is still reluctant and embarrassed, though {he} no longer fights it"
	ElseIf level == 4
		Return "is resigned to the work; {he} is cold and businesslike and keeps {his} distance"
	ElseIf level == 5
		Return "has got used to the work; {he} is matter-of-fact about it, neither eager nor unwilling"
	ElseIf level == 6
		Return "has come to terms with the work and is starting to take some pride in pleasing customers"
	ElseIf level == 7
		Return "is comfortable with the work; {he} is friendly and confident with customers"
	ElseIf level == 8
		Return "enjoys the work and the attention; {he} is warm and flirtatious"
	ElseIf level == 9
		Return "is proud to be one of the brothel's best; {he} is eager and seductive"
	EndIf
	Return "loves this work and is the brothel's star; {he} welcomes every customer with open enthusiasm"
EndFunction

; How the worker agrees when always accepting (Gendered's tokens).
String Function AcceptManner(Int level)
	If level <= 2
		Return "reluctantly, because {he} has no choice"
	ElseIf level <= 4
		Return "without enthusiasm"
	ElseIf level <= 6
		Return "matter-of-factly"
	ElseIf level <= 8
		Return "warmly"
	EndIf
	Return "eagerly"
EndFunction

; What the brothel is, by its level.
String Function BrothelReputation(Int level)
	If level <= 1
		Return "a shabby back-room operation few have heard of"
	ElseIf level == 2
		Return "a small, little-known house"
	ElseIf level == 3
		Return "a modest house a few locals whisper about"
	ElseIf level == 4
		Return "a house with a growing number of regulars"
	ElseIf level == 5
		Return "a respectable house known around town"
	ElseIf level == 6
		Return "a popular house that draws customers from nearby towns"
	ElseIf level == 7
		Return "a well-regarded house known for fine company"
	ElseIf level == 8
		Return "a renowned house talked about across the hold"
	ElseIf level == 9
		Return "one of the most famous houses in Skyrim"
	EndIf
	Return "the most celebrated house of pleasure in all of Skyrim"
EndFunction

; The MCM's level lines: the brothel, the worker picked in the worker list, and the player.
Function ShowLevels()
	SetModSettingString("sBrothelLevel:General", BrothelLevel() as String)
	SetModSettingString("sBrothelNext:General", NextText(GoldToNext(brothelGross, BrothelLevelStep())))
	Actor picked = PickedWorker()
	If picked
		SetModSettingString("sPickedLevel:General", WorkerLevel(picked) as String)
		SetModSettingString("sPickedNext:General", NextText(GoldToNext(WorkerGross(picked), WorkerLevelStep())))
	Else
		SetModSettingString("sPickedLevel:General", "-")
		SetModSettingString("sPickedNext:General", "-")
	EndIf
	Actor player = Game.GetPlayer()
	SetModSettingString("sPlayerLevel:General", WorkerLevel(player) as String)
	SetModSettingString("sPlayerNext:General", NextText(GoldToNext(WorkerGross(player), WorkerLevelStep())))
EndFunction

String Function NextText(Int gold)
	If gold <= 0
		Return "MAX"
	EndIf
	Return gold as String
EndFunction

; The worker picked in the MCM's worker list, or None.
Actor Function PickedWorker()
	If !workerMenuNames
		Return None
	EndIf
	Int index = workerMenuNames.Find(GetModSettingString("sWorkerPick:General"))
	If index >= 0 && index < workerCount
		Return workers[index]
	EndIf
	Return None
EndFunction

; Debug (MCM): set a level outright; the totals move to that level's start.
Function DebugSetBrothelLevel()
	brothelGross = (DebugLevel("iDebugBrothelLevel:General") - 1) * BrothelLevelStep()
	ShowLevels()
	RefreshMenu()
EndFunction

Function DebugSetWorkerLevel()
	DebugSetLevelOf(PickedWorker())
EndFunction

Function DebugSetPlayerLevel()
	DebugSetLevelOf(Game.GetPlayer())
EndFunction

Function DebugSetLevelOf(Actor worker)
	If !worker
		Debug.Notification("$SNB_NoTarget")
		Return
	EndIf
	Int level = DebugLevel("iDebugWorkerLevel:General")
	StorageUtil.SetIntValue(worker, "SNB_Gross", (level - 1) * WorkerLevelStep())
	If worker != Game.GetPlayer()
		SkyrimNetApi.RegisterPersistentEvent(worker.GetDisplayName() + Gendered(" now feels this way about {his} work at the brothel: {he} " \
			+ WorkerAttitude(level) + ".", worker), worker, None)
	EndIf
	ShowLevels()
	RefreshMenu()
EndFunction

Int Function DebugLevel(String setting)
	Int level = GetModSettingInt(setting)
	If level < 1
		Return 1
	ElseIf level > MaxLevel
		Return MaxLevel
	EndIf
	Return level
EndFunction

; ---------------------------------------------------------------------------------------------
; Workers inviting customers
; ---------------------------------------------------------------------------------------------

; With "Workers invite customers" on (MCM), every so often a free NPC worker walks up to a free
; customer and offers her company; the customer answers in conversation (AcceptWorkerOffer /
; DeclineWorkerOffer), and one who gives no clear answer in time takes the offer: he came to buy.
; A player who works invites customers through the conversation topic instead (PlayerSolicits).

Int Property PlayerSolicitTalkID = 0x809 AutoReadOnly
Int Property SolicitTopicID = 0x80B AutoReadOnly
String Property ChoicesTagSolicit = "SNB_Solicit" AutoReadOnly
; Real time (this session) of the next invitation; set again on every load.
Float solicitNextAt

Float Function SolicitIntervalSeconds()
	Int seconds = GetModSettingInt("iSolicitInterval:General")
	If seconds < 10
		seconds = 10
	EndIf
	Return seconds as Float
EndFunction

Bool Function SolicitDue()
	If !GetModSettingBool("bWorkerSolicit:General") || Utility.GetCurrentRealTime() < solicitNextAt
		Return False
	EndIf
	solicitNextAt = Utility.GetCurrentRealTime() + SolicitIntervalSeconds()
	Return True
EndFunction

Function WorkerSolicitRound()
	If !brothelCell || Game.GetPlayer().GetParentCell() != brothelCell || Utility.IsInMenuMode() \
			|| WorkerDealCount() >= MaxConcurrent()
		Return
	EndIf
	Actor worker = PickWorker(False, SolicitMinLevel)
	If !worker
		Return
	EndIf
	Actor customer = PickCustomer(worker)
	If customer
		WorkerSolicits(worker, customer)
	EndIf
EndFunction

Function WorkerSolicits(Actor worker, Actor customer)
	Int slot = ReserveDeal(worker, customer)
	If slot < 0
		Return
	EndIf
	Int serial = dealSerials[slot]
	dealSolicited[slot] = True
	MarkCustomerSpot(slot)
	AnnounceApproach(worker, customer)
	ApproachWorker(worker, customer)
	If !AcquireTalk(slot, serial)
		Return
	EndIf
	dealStates[slot] = DealPending
	Float offeredAt = Utility.GetCurrentRealTime()
	; Left to the LLM, the customer turned nearly every invitation down. The answer is rolled
	; against the MCM's chance instead; the narration tells him which it is, and his answer in
	; conversation (AcceptWorkerOffer / DeclineWorkerOffer) no longer decides it.
	Bool willAccept = Utility.RandomInt(1, 100) <= GetModSettingInt("iSolicitAccept:General")
	SkyrimNetApi.DirectNarration(SolicitNarration(worker, customer, willAccept), worker, customer)
	Float waited = 0.0
	While DealAlive(slot, serial) && dealStates[slot] == DealPending && waited < DealTimeoutSeconds && !AnswerSpoken(slot)
		KeepClose(slot)
		Utility.Wait(0.5)
		waited += 0.5
	EndWhile
	If !DealAlive(slot, serial)
		ReleaseTalk()
		Return
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Invitation: " + worker.GetDisplayName() + " to " + customer.GetDisplayName() + ", rolled " + willAccept \
			+ ", answer " + dealStates[slot])
	EndIf
	If !willAccept
		Debug.Notification("$SNB_CustomerDeclined")
		ReleaseTalk()
		ReleaseDeal(slot)
		Return
	EndIf
	dealStates[slot] = DealAccepted
	PayForDeal(slot)
	WaitForSpeech(offeredAt, slot)
	ReleaseTalk()
	Utility.Wait(1.5)
	If DealAlive(slot, serial)
		StartBrothelScene(slot)
	EndIf
EndFunction

; Tells the worker to make her offer now, in her own words; nothing is paid before he agrees.
; The customer's answer to an invitation, rolled beforehand, as the LLM is told it.
String Function SolicitAnswer(Actor customer, Bool willAccept)
	String c = customer.GetDisplayName()
	If willAccept
		Return " " + c + " came to the brothel tonight for exactly this, likes what " + HeOf(customer) + " sees, and is going to say yes."
	EndIf
	Return " " + c + " is not in the mood tonight and is going to turn the offer down politely."
EndFunction

String Function SolicitNarration(Actor worker, Actor customer, Bool willAccept)
	String w = worker.GetDisplayName()
	String c = customer.GetDisplayName()
	Int payment = GetModSettingInt("iPayment:General")
	String answer = SolicitAnswer(customer, willAccept)
	String his = HisOf(worker)
	Return w + " sells " + his + " company for gold at this brothel; " + c + " is here as a customer and has not been with anyone yet. " \
		+ w + " has walked up to " + c + " and now, in " + his + " own words, offers " + HimOf(customer) + " " + his + " company tonight for " + payment \
		+ " gold, then waits for " + HisOf(customer) + " answer. Nothing has been paid yet: " + c + " pays the moment " + HeOf(customer) + " agrees." \
		+ answer + ApproachStyle(w, "worker") + " (In a way that fits how " + HeOf(worker) + " feels about the work.)" + LevelContext(worker) + AcquaintanceContext(worker, customer)
EndFunction

; The player's topic, as a worker: the player offers this person their company.
Function SolicitTopicChosen(Actor customer)
	PlayerWantsTalk()
	pendingRecommend = customer
	QueueAction("solicit", -1, 0.5)
EndFunction

; The player, working as one of the girls, offers this person their company. Through SkyrimNet Player
; Choices the player picks how to put it; the person answers, taking or declining the offer
; (AcceptWorkerOffer / DeclineWorkerOffer; no clear answer counts as taking it), then asks which
; position the player would like, and the scene starts.
Function PlayerSolicits(Actor customer)
	Actor player = Game.GetPlayer()
	If !PlayerWorks() || !brothelCell || player.GetParentCell() != brothelCell
		Debug.Notification("$SNB_NotInBrothel")
		Return
	EndIf
	If IsInDeal(player) || InScene(player)
		Debug.Notification("$SNB_PlayerBusy")
		Return
	EndIf
	If !IsFreeCustomer(customer, player)
		Debug.Notification("$SNB_NoCustomer")
		Return
	EndIf
	Int slot = ReserveDeal(player, customer)
	If slot < 0
		Debug.Notification("$SNB_PlayerBusy")
		Return
	EndIf
	Int serial = dealSerials[slot]
	dealSolicited[slot] = True
	MarkCustomerSpot(slot)
	If !AcquireTalk(slot, serial)
		Return
	EndIf
	dealStates[slot] = DealPending
	Int payment = GetModSettingInt("iPayment:General")
	String p = player.GetDisplayName()
	String c = customer.GetDisplayName()
	; As with the workers' invitations, the answer is rolled against the MCM's chance and the
	; customer is told which it is (see WorkerSolicits).
	Bool willAccept = Utility.RandomInt(1, 100) <= GetModSettingInt("iSolicitAccept:General")
	Int picked = 0
	If ChoicesReady()
		String[] intents = new String[3]
		; Two different ways from the worker list in approaches.json, so the replies differ each time. The
		; ways are written in the third person ("hums a tune"): "you hums" read as someone else speaking.
		Int styles = JsonUtil.StringListCount(ApproachesFile, "worker")
		If styles >= 2
			Int first = Utility.RandomInt(0, styles - 1)
			Int second = (first + Utility.RandomInt(1, styles - 1)) % styles
			intents[0] = "offer " + c + " your company tonight for " + payment + " gold; your way of putting it: like someone who " + JsonUtil.StringListGet(ApproachesFile, "worker", first)
			intents[1] = "offer " + c + " your company tonight for " + payment + " gold; your way of putting it: like someone who " + JsonUtil.StringListGet(ApproachesFile, "worker", second)
		Else
			intents[0] = "offer " + c + " your company tonight for " + payment + " gold, warmly"
			intents[1] = "offer " + c + " your company tonight for " + payment + " gold, teasingly"
		EndIf
		intents[2] = "say it was nothing after all"
		picked = AskPlayer(customer, p + " offers " + c + " a night together for gold", \
			p + " works at this brothel, selling their company for gold. " + c + " is here as a customer. " + p + " walks up to " + c \
			+ " to offer a night together for " + payment + " gold. Nothing has been paid yet: " + c + " pays the moment " + HeOf(customer) + " agrees." + AcquaintanceContext(player, customer), \
			intents, ChoicesTagSolicit, slot, !willAccept, True, SolicitAnswer(customer, willAccept))
	EndIf
	If !DealAlive(slot, serial)
		ReleaseTalk()
		Return
	EndIf
	If picked < 0 || picked > 1
		ReleaseTalk()
		ReleaseDeal(slot)
		Return
	EndIf
	; A customer turning the offer down answers the player's line in Player Choices, told the rolled
	; answer with it (AskPlayer's answerNote): left to himself he turned nearly every offer down. One
	; saying yes does not answer there: his yes opens the position question below, one line instead
	; of two (his separate answer took some twenty seconds). The choices conversation has ended once
	; AskPlayer returns, so nothing is waited for here.
	If !ChoicesReady()
		Float waited = 0.0
		While DealAlive(slot, serial) && waited < 10.0 && !AnswerSpoken(slot)
			Utility.Wait(0.5)
			waited += 0.5
		EndWhile
	EndIf
	If !DealAlive(slot, serial)
		ReleaseTalk()
		Return
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Invitation: " + p + " to " + c + ", rolled " + willAccept + ", answer " + dealStates[slot])
	EndIf
	If !willAccept
		Debug.Notification("$SNB_CustomerDeclined")
		ReleaseTalk()
		ReleaseDeal(slot)
		Return
	EndIf
	dealStates[slot] = DealAccepted
	PayForDeal(slot)
	String reaction = ""
	If !lastAskAnswered
		String said = ""
		If choiceText != ""
			said = ", saying: \"" + choiceText + "\""
		EndIf
		reaction = p + " has just offered " + c + " a night together for " + payment + " gold" + said + ". " + c \
			+ " came to the brothel tonight for exactly this and accepts, and has not answered yet. In one short line, " + c \
			+ " says yes and, in the same breath, asks " + p + " what they would like to do tonight."
	EndIf
	String positionTag = AskPosition(slot, False, False, reaction)
	If reaction != "" && !positionAsked
		; No position question after all: the customer still says yes.
		CustomerReacts(customer, p + " has just offered " + c + " a night together for " + payment + " gold" \
			+ ". " + c + " accepts the offer in a few words.")
	EndIf
	If positionTag == "-"
		ReleaseTalk()
		ReleaseDeal(slot)
		Return
	EndIf
	Utility.Wait(1.0)
	If DealAlive(slot, serial)
		PlayerTrace("timing: scene start t=" + Utility.GetCurrentRealTime())
		StartBrothelScene(slot, positionTag)
	EndIf
	ReleaseTalkAfterChoices()
EndFunction

; ---------------------------------------------------------------------------------------------
; The player buys a worker's company (only while not working here; MCM "Buy workers")
; ---------------------------------------------------------------------------------------------

Int Property PlayerBuyTalkID = 0x82A AutoReadOnly
Int Property BuyTopicID = 0x82C AutoReadOnly
String Property ChoicesTagBuy = "SNB_Buy" AutoReadOnly

Bool Function BuyingAllowed()
	Return !PlayerWorks() && GetModSettingBool("bPlayerBuys:General")
EndFunction

; The player's topic with a worker.
Function BuyTopicChosen(Actor worker)
	PlayerWantsTalk()
	pendingRecommend = worker
	QueueAction("buy", -1, 0.5)
EndFunction

; Whether the worker takes the player's gold: always when refusing is not allowed (MCM "Always accept"
; on, or "Allow refusing" off), otherwise more likely the higher the worker's level (46% at 1, 100%
; at 10). Rolled beforehand, as for invitations: the worker is told the answer, so it comes at once.
Bool Function WorkerTakesPlayer(Actor worker)
	If !CanRefuse()
		Return True
	EndIf
	Return Utility.RandomInt(1, 100) <= 40 + 6 * WorkerLevel(worker)
EndFunction

; The worker's answer to the player's offer, as the LLM is told it before the worker speaks.
String Function BuyAnswer(Actor worker, Bool willAccept)
	String w = worker.GetDisplayName()
	If willAccept
		Return " " + w + " is going to take the gold and say yes."
	EndIf
	Return Gendered(" " + w + " is not willing tonight and is going to turn the offer down, in a sentence or two.", worker)
EndFunction

; The player, as a customer, buys this worker's company: picks how to put it (Player Choices), pays
; the moment the worker agrees, the worker's yes and question about the position come as one line,
; and the scene starts on the pick. It follows PlayerSolicits step for step, and is as quick.
Function PlayerBuys(Actor worker)
	Actor player = Game.GetPlayer()
	If !BuyingAllowed() || !brothelCell || player.GetParentCell() != brothelCell
		Debug.Notification("$SNB_NotInBrothel")
		Return
	EndIf
	If IsInDeal(player) || InScene(player)
		Debug.Notification("$SNB_PlayerBusy")
		Return
	EndIf
	If !worker || workers.Find(worker) < 0 || worker.IsDead() || IsInDeal(worker) || InScene(worker)
		Debug.Notification("$SNB_WorkerBusy")
		Return
	EndIf
	Int payment = GetModSettingInt("iPayment:General")
	If player.GetItemCount(Game.GetFormFromFile(0x00000F, "Skyrim.esm")) < payment
		Debug.Notification("$SNB_NotEnoughGold")
		Return
	EndIf
	Int slot = ReserveDeal(worker, player)
	If slot < 0
		Debug.Notification("$SNB_PlayerBusy")
		Return
	EndIf
	Int serial = dealSerials[slot]
	; Its answer is decided here, so the worker's accept / refuse actions keep out of it.
	dealSolicited[slot] = True
	MarkCustomerSpot(slot)
	If !AcquireTalk(slot, serial)
		Return
	EndIf
	dealStates[slot] = DealPending
	String p = player.GetDisplayName()
	String w = worker.GetDisplayName()
	Bool willAccept = WorkerTakesPlayer(worker)
	Int picked = ChoiceUnavailable
	If ChoicesReady()
		String[] intents = new String[3]
		; Two different ways from the customer list in approaches.json, so the lines differ each time.
		Int styles = JsonUtil.StringListCount(ApproachesFile, "customer")
		If styles >= 2
			Int first = Utility.RandomInt(0, styles - 1)
			Int second = (first + Utility.RandomInt(1, styles - 1)) % styles
			intents[0] = "offer " + w + " " + payment + " gold for a night together; your way of putting it: like someone who " + JsonUtil.StringListGet(ApproachesFile, "customer", first)
			intents[1] = "offer " + w + " " + payment + " gold for a night together; your way of putting it: like someone who " + JsonUtil.StringListGet(ApproachesFile, "customer", second)
		Else
			intents[0] = "offer " + w + " " + payment + " gold for a night together, plainly"
			intents[1] = "offer " + w + " " + payment + " gold for a night together, with a compliment"
		EndIf
		intents[2] = "say it was nothing after all"
		picked = AskPlayer(worker, p + " offers " + w + " gold for a night together", \
			w + Gendered(" works at this brothel, selling {his} company for gold. ", worker) + p + " is here as a customer and walks up to " + w \
			+ " to offer " + payment + " gold for a night together. Nothing has been paid yet: " + p + " pays the moment " + w + " agrees." + LevelContext(worker) + AcquaintanceContext(worker, player), \
			intents, ChoicesTagBuy, slot, !willAccept, True, BuyAnswer(worker, willAccept))
	EndIf
	If !DealAlive(slot, serial)
		ReleaseTalk()
		Return
	EndIf
	If picked < 0 || picked > 1
		ReleaseTalk()
		ReleaseDeal(slot)
		Return
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Purchase: " + p + " from " + w + ", rolled " + willAccept)
	EndIf
	If !willAccept
		Debug.Notification("$SNB_WorkerDeclined")
		ReleaseTalk()
		ReleaseDeal(slot)
		Return
	EndIf
	dealStates[slot] = DealAccepted
	PayForDeal(slot)
	; As with the player's invitations: the worker's yes opens the position question, one line.
	String said = ""
	If choiceText != ""
		said = ", saying: \"" + choiceText + "\""
	EndIf
	String reaction = p + " has just offered " + w + " " + payment + " gold for a night together" + said + ". " + w \
		+ Gendered(" takes the gold and accepts, " + AcceptManner(WorkerLevel(worker)) + ", and has not answered yet. In one short line, ", worker) \
		+ w + " says yes and, in the same breath, asks " + p + " what they would like to do tonight." + LevelContext(worker)
	String positionTag = AskPosition(slot, False, False, reaction)
	If !positionAsked
		CustomerReacts(worker, p + " has just paid " + w + " " + payment + " gold for a night together. " + w + " accepts in a few words.")
	EndIf
	If positionTag == "-"
		ReleaseTalk()
		ReleaseDeal(slot)
		Return
	EndIf
	Utility.Wait(1.0)
	If DealAlive(slot, serial)
		PlayerTrace("timing: scene start t=" + Utility.GetCurrentRealTime())
		StartBrothelScene(slot, positionTag)
	EndIf
	ReleaseTalkAfterChoices()
EndFunction

; SexLab's end hook for the brothel's scenes: the pair's deal is done (it was paid when accepted).
Event OnBrothelSceneEnd(Int aiThreadID, Bool abHasPlayer)
	EndDealScene(aiThreadID, False)
EndEvent

; OStim sends this for every thread that ends, the brothel's and others'; only a thread one of the
; brothel's OStim deals is in ends a deal.
Event OnOStimThreadEnd(String eventName, String json, Float threadID, Form sender)
	EndDealScene(threadID as Int, True)
EndEvent

; The deal whose scene in this framework ran in this thread is done. Thread IDs are each framework's
; own (SexLab's and OStim's both start at 0), so the framework is matched too.
Function EndDealScene(Int threadID, Bool ostim)
	Int slot = -1
	Int i = 0
	While i < DealSlots && slot < 0
		If dealStates[i] == DealInScene && dealThreads[i] == threadID && dealOStim[i] == ostim
			slot = i
		EndIf
		i += 1
	EndWhile
	If slot < 0
		Return
	EndIf
	Actor worker = dealWorkers[slot]
	Int kept = dealPaidWorker[slot]
	StepOffBed(slot)
	ReleaseDeal(slot)
	RecordSale(worker, kept)
EndFunction

; SexLab leaves the pair standing where the scene was: on the bed, in the way of the next pair put
; on it. Once SexLab has let them go, an NPC still on the bed is moved off it, to where the customer
; stood before walking over (dealSpots). The bed stays the pair's until then.
Float Property OnBedDistance = 120.0 AutoReadOnly

Function StepOffBed(Int slot)
	ObjectReference bed = dealBeds[slot]
	If !bed || !dealSpots[slot]
		Return
	EndIf
	Utility.Wait(1.5)
	Actor player = Game.GetPlayer()
	Actor[] pair = new Actor[2]
	pair[0] = dealCustomers[slot]
	pair[1] = dealWorkers[slot]
	Int i = 0
	While i < 2
		Actor one = pair[i]
		If one && one != player && !one.IsDead() && one.GetDistance(bed) <= OnBedDistance
			one.MoveTo(dealSpots[slot], 60.0 * i, 0.0, 0.0)
		EndIf
		i += 1
	EndWhile
EndFunction

; Whether someone other than this pair stands on the bed (a pair SexLab let go of, someone passing).
Bool Function BedOccupied(ObjectReference bed, Actor[] positions)
	Actor[] near = MiscUtil.ScanCellNPCs(bed, OnBedDistance * 0.6, None, True)
	Int i = 0
	While i < near.Length
		If near[i] && near[i] != positions[0] && near[i] != positions[1]
			Return True
		EndIf
		i += 1
	EndWhile
	Return False
EndFunction

; ---------------------------------------------------------------------------------------------
; Workers' small talk
; ---------------------------------------------------------------------------------------------

; With "Workers chat" on (MCM), every so often two free NPC workers standing near each other in
; the brothel gossip between customers about a topic from gossip.json (Data/SKSE/Plugins/
; skyrimnet_Brothel/gossip.json: "topics", each with its line in "examples"). Only while the player
; is in the brothel and no one else is talking (AcquireTalk's flag), so a deal's conversation is
; never talked over.

String Property GossipFile = "../skyrimnet_Brothel/gossip.json" AutoReadOnly
Float Property ChatDistance = 1024.0 AutoReadOnly
; Real time (this session) of the next chat; set again on every load.
Float chatNextAt
; The topic of the last chat, not picked twice in a row.
Int lastChatTopic = -1

Float Function ChatIntervalSeconds()
	Int seconds = GetModSettingInt("iChatInterval:General")
	If seconds < 30
		seconds = 30
	EndIf
	Return seconds as Float
EndFunction

Bool Function ChatDue()
	If !GetModSettingBool("bWorkerChat:General") || Utility.GetCurrentRealTime() < chatNextAt
		Return False
	EndIf
	chatNextAt = Utility.GetCurrentRealTime() + ChatIntervalSeconds()
	Return True
EndFunction

; Can this worker stop for a chat: an NPC worker (not the owner) in the brothel, free of deals,
; scenes and fights.
Bool Function FreeToChat(Actor worker)
	Return worker && worker != brothelOwner && !worker.IsDead() && worker.GetParentCell() == brothelCell \
		&& !IsInDeal(worker) && !InScene(worker) && !worker.IsInCombat()
EndFunction

Function WorkerChatRound()
	If !brothelCell || Game.GetPlayer().GetParentCell() != brothelCell || Utility.IsInMenuMode() \
			|| TurnTaken(Utility.GetCurrentRealTime(), False)
		Return
	EndIf
	Int topicCount = JsonUtil.StringListCount(GossipFile, "topics")
	If topicCount == 0
		Return
	EndIf
	; A random free worker, then the free worker nearest her.
	Actor[] free = new Actor[64]
	Int count = 0
	Int i = 0
	While i < workerCount
		If FreeToChat(workers[i])
			free[count] = workers[i]
			count += 1
		EndIf
		i += 1
	EndWhile
	If count < 2
		Return
	EndIf
	Actor speaker = free[Utility.RandomInt(0, count - 1)]
	Actor listener = None
	Float nearest = ChatDistance
	i = 0
	While i < count
		If free[i] != speaker && speaker.GetDistance(free[i]) <= nearest
			listener = free[i]
			nearest = speaker.GetDistance(free[i])
		EndIf
		i += 1
	EndWhile
	If !listener
		Return
	EndIf
	Int topicIndex = Utility.RandomInt(0, topicCount - 1)
	If topicIndex == lastChatTopic && topicCount > 1
		topicIndex = (topicIndex + 1) % topicCount
	EndIf
	lastChatTopic = topicIndex
	String s = speaker.GetDisplayName()
	String l = listener.GetDisplayName()
	String narration = s + " and " + l + " both work at this brothel. Between customers, " + s + " starts gossiping with " + l \
		+ " the way people in this trade talk among themselves: frank, wry, a little bitter at times. Topic: " \
		+ JsonUtil.StringListGet(GossipFile, "topics", topicIndex)
	String example = JsonUtil.StringListGet(GossipFile, "examples", topicIndex)
	If example != ""
		narration += " The kind of thing one of them might say: \"" + example + "\""
	EndIf
	narration += " " + s + " speaks a few lines and " + l + " answers in kind."
	; The turn is checked again here, with nothing in between that lets another thread in: one may
	; have taken it while the pair was being picked.
	Float startedAt = Utility.GetCurrentRealTime()
	If TurnTaken(startedAt, False)
		Return
	EndIf
	talking = True
	talkingSince = startedAt
	SkyrimNetApi.DirectNarration(narration, speaker, listener)
	WaitForSpeech(startedAt, -1)
	ReleaseTalk()
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Chat: " + s + " and " + l + ", topic " + topicIndex)
	EndIf
EndFunction

; ---------------------------------------------------------------------------------------------
; Scouting debtors (needs IOU Ledger; off on its own without it)
; ---------------------------------------------------------------------------------------------
; Talking to an NPC who owes money on IOU Ledger, the player may offer them work at the brothel to
; pay it off. If they agree they become a worker and go to the current brothel; a share of what they
; keep from each customer pays the debt (IOULedger_PayDebt). Once it is paid they stay, or quit when
; the MCM says so. IOU Ledger is never named as a master: it is found by its plugin name and only
; spoken to through its mod events and the values it keeps on the NPC. Scouted workers keep working
; if it is removed later.

Int Property PlayerScoutTalkID = 0x82E AutoReadOnly
Int Property ScoutTopicID = 0x830 AutoReadOnly
Int Property DebtorFactionID = 0x832 AutoReadOnly
String Property ChoicesTagScout = "SNB_Scout" AutoReadOnly
String Property LedgerPlugin = "IOULedger.esp" AutoReadOnly
String Property LedgerDebtKey = "IOULedger_Debt" AutoReadOnly
String Property LedgerCreditorKey = "IOULedger_Creditor" AutoReadOnly
String Property LedgerDebtorsKey = "IOULedger_Debtors" AutoReadOnly
; On the NPC: 1 while a scouted worker pays off a debt, 2 once it is paid.
String Property ScoutedKey = "SNB_Scouted" AutoReadOnly
String Property ScoutRepaidKey = "SNB_DebtRepaid" AutoReadOnly
; On this quest: the NPCs this mod has put in the debtor faction.
String Property DebtorTaggedKey = "SNB_DebtorTagged" AutoReadOnly
; ScoutedKey for someone who owes nothing and works of their own free will: may quit after any customer.
Int Property ScoutedFree = 3 AutoReadOnly
Int Property PlayerRecruitTalkID = 0x833 AutoReadOnly
Int Property RecruitTopicID = 0x835 AutoReadOnly

Bool ledgerPresent
; Scouted workers still on their way, and the brothel each is going to.
Actor[] scoutsWalking
Cell[] scoutsTo

Faction Function DebtorFaction()
	Return Game.GetFormFromFile(DebtorFactionID, PluginName) as Faction
EndFunction

; On every load: whether IOU Ledger is there, and the debtor faction brought up to date with it.
Function DetectLedger()
	ledgerPresent = Game.IsPluginInstalled(LedgerPlugin)
	If !scoutsWalking
		scoutsWalking = new Actor[10]
	EndIf
	If !scoutsTo
		scoutsTo = new Cell[10]
	EndIf
	If ledgerPresent
		RegisterForModEvent("IOULedger_DebtChanged", "OnLedgerDebtChanged")
	EndIf
	SyncDebtors()
	If brothelCells
		SettleScouts()
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Scouting: IOU Ledger " + ledgerPresent)
	EndIf
EndFunction

Bool Function ScoutingOn()
	Return ledgerPresent && GetModSettingBool("bScoutDebtors:General") && brothelCells && BrothelCount() > 0
EndFunction

; What the NPC owes on the ledger now; 0 without IOU Ledger.
Int Function LedgerDebt(Actor npc)
	If !ledgerPresent || !npc
		Return 0
	EndIf
	Return StorageUtil.GetIntValue(npc, LedgerDebtKey)
EndFunction

; The scouting topic is offered to NPCs in the debtor faction: those owing money while scouting is on.
Function SyncDebtors()
	Faction mark = DebtorFaction()
	Bool on = ledgerPresent && GetModSettingBool("bScoutDebtors:General")
	Int i = StorageUtil.FormListCount(Self, DebtorTaggedKey) - 1
	While i >= 0
		Actor tagged = StorageUtil.FormListGet(Self, DebtorTaggedKey, i) as Actor
		If !tagged
			StorageUtil.FormListRemoveAt(Self, DebtorTaggedKey, i)
		ElseIf !on || LedgerDebt(tagged) <= 0 || workers.Find(tagged) >= 0
			tagged.RemoveFromFaction(mark)
			StorageUtil.FormListRemoveAt(Self, DebtorTaggedKey, i)
		EndIf
		i -= 1
	EndWhile
	If !on
		Return
	EndIf
	i = StorageUtil.FormListCount(None, LedgerDebtorsKey) - 1
	While i >= 0
		TagDebtor(StorageUtil.FormListGet(None, LedgerDebtorsKey, i) as Actor)
		i -= 1
	EndWhile
EndFunction

; Workers are not offered the topic: they work here already.
Function TagDebtor(Actor npc)
	If npc && !npc.IsDead() && LedgerDebt(npc) > 0 && workers.Find(npc) < 0 && !npc.IsInFaction(DebtorFaction())
		npc.AddToFaction(DebtorFaction())
		StorageUtil.FormListAdd(Self, DebtorTaggedKey, npc, False)
	EndIf
EndFunction

Function UntagDebtor(Actor npc)
	If npc
		npc.RemoveFromFaction(DebtorFaction())
		StorageUtil.FormListRemove(Self, DebtorTaggedKey, npc, True)
	EndIf
EndFunction

; From IOU Ledger whenever a debt changes; total 0: the debt is gone (paid, or the bond taken away).
Event OnLedgerDebtChanged(Form debtor, Int total)
	Actor npc = debtor as Actor
	If !npc
		Return
	EndIf
	If total > 0
		If GetModSettingBool("bScoutDebtors:General")
			TagDebtor(npc)
		EndIf
		Return
	EndIf
	UntagDebtor(npc)
	If StorageUtil.GetIntValue(npc, ScoutedKey) == 1 && workers.Find(npc) >= 0
		DebtPaidOff(npc)
	EndIf
EndEvent

Bool Function RecruitingOn()
	Return GetModSettingBool("bScoutAnyone:General") && brothelCells && BrothelCount() > 0
EndFunction

; The recruiting topic (someone who owes nothing) was picked: the conversation runs once the
; dialogue menu has closed.
Function RecruitTopicChosen(Actor npc)
	PlayerWantsTalk()
	pendingRecommend = npc
	QueueAction("recruit", -1, 0.5)
EndFunction

; After each customer, a worker who came of their own free will may quit (MCM's chance): taken off
; the list at once, they tell the player, if the player is there, that they are quitting and why,
; and go back to their own life.
Function MaybeQuit(Actor worker)
	If !worker || StorageUtil.GetIntValue(worker, ScoutedKey) != ScoutedFree
		Return
	EndIf
	If Utility.RandomInt(1, 100) > GetModSettingInt("iRecruitQuit:General")
		Return
	EndIf
	Int index = workers.Find(worker)
	If index < 0
		Return
	EndIf
	Actor player = Game.GetPlayer()
	String n = worker.GetDisplayName()
	Int served = StorageUtil.GetIntValue(worker, "SNB_Served")
	RemoveWorkerAt(index)
	ShowWorkerCount()
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Scouting: " + n + " quits after " + served + " customers")
	EndIf
	SkyrimNetApi.RegisterPersistentEvent(n + " has quit working at the brothel, of " + HisOf(worker) + " own free will, after " + served 		+ " customers there.", worker, None)
	Debug.Notification(Phrase("recruitQuitBefore", "") + n + Phrase("recruitQuitAfter", " has quit the brothel and leaves."))
	If !brothelCell || player.GetParentCell() != brothelCell || worker.GetParentCell() != brothelCell || !worker.Is3DLoaded()
		Return
	EndIf
	AcquireNpcTalk()
	Float spokenAt = Utility.GetCurrentRealTime()
	; A goodbye that settles it. "And then leaves" made the worker, who often lives where the brothel
	; is and so never walks off, keep urging the player to leave with them under SkyrimNet's
	; continuous scene mode.
	SkyrimNetApi.DirectNarration(n + " has just seen to a customer at the brothel, where " + HeOf(worker) + " has worked of " + HisOf(worker) 		+ " own free will (" + served + " customers so far), and has decided to quit. In one or two short sentences of " + HisOf(worker) 		+ " own, " + n + " tells " + player.GetDisplayName() + " that " + HeOf(worker) + " is quitting the brothel and why, a reason that fits who " 		+ HeOf(worker) + " is and how the work went. It is a goodbye that settles the matter: " + HeOf(worker) + " asks nothing of " 		+ player.GetDisplayName() + ", invites no one anywhere and expects no answer, and has nothing more to say about it afterwards; " 		+ HeOf(worker) + " simply goes back to " + HisOf(worker) + " own life.", worker, player)
	WaitForSpeech(spokenAt, -1)
	ReleaseTalk()
EndFunction

; A worker's talking turn without a deal: waits while someone else talks (or the player wants to),
; at most TalkTurnTimeoutSeconds, then takes it.
Function AcquireNpcTalk()
	Float started = Utility.GetCurrentRealTime()
	Float now = started
	While TurnTaken(now, False) && now - started < TalkTurnTimeoutSeconds
		Utility.Wait(0.5)
		now = Utility.GetCurrentRealTime()
	EndWhile
	talking = True
	talkingSince = Utility.GetCurrentRealTime()
	playerHoldsTalk = False
EndFunction

; The scouting topic was picked: the conversation runs once the dialogue menu has closed.
Function ScoutTopicChosen(Actor npc)
	PlayerWantsTalk()
	pendingRecommend = npc
	QueueAction("scout", -1, 0.5)
EndFunction

; The player's talking turn without a deal: waits while another pair talks, at most as long as the
; player's wish for the turn holds the others back, then takes it.
Function AcquirePlayerTalk()
	PlayerWantsTalk()
	Float started = Utility.GetCurrentRealTime()
	Float now = started
	While TurnTaken(now, True) && now - started < PlayerWaitTimeoutSeconds
		Utility.Wait(0.5)
		now = Utility.GetCurrentRealTime()
	EndWhile
	talking = True
	talkingSince = Utility.GetCurrentRealTime()
	playerHoldsTalk = True
	playerWantsTalk = False
EndFunction

; The NPC's answer, rolled beforehand, as the LLM is told it.
String Function ScoutAnswer(Actor npc, Bool willAccept, Bool forDebt = True)
	String n = npc.GetDisplayName()
	If !forDebt
		If willAccept
			Return " " + n + " is tempted by the gold and is going to agree, in a way that fits who " + HeOf(npc) + " is."
		EndIf
		Return " " + n + " has no wish to do that kind of work and is going to turn the offer down, in a way that fits who " + HeOf(npc) + " is."
	EndIf
	If willAccept
		Return " " + n + " sees no other way to pay what " + HeOf(npc) + " owes and is going to agree, in a way that fits who " + HeOf(npc) + " is."
	EndIf
	Return " " + n + " is not willing to do that kind of work and is going to turn the offer down, in a way that fits who " + HeOf(npc) + " is."
EndFunction

; The player offers this debtor work at a brothel. Through the built-in Player Choices the player
; picks how to put it; the answer is rolled against the MCM's chance for scouting and the NPC is
; told it (AskPlayer's answerNote). With one brothel the lines differ in how the offer is put; with
; several, each line offers work at one of them, and the brothel picked is where the NPC goes. On
; yes the NPC becomes a worker and sets off for that brothel.
; The brothels a scouting offer names, one line each (the choices menu holds MaxScoutBrothels plus
; "never mind"): the current one first, then the others nearest the player first, by the player's
; distance to their front door outside; one whose door is unknown or in another worldspace comes
; last. Unused places are None.
Int Property MaxScoutBrothels = 4 AutoReadOnly

Cell[] Function BrothelsOnOffer()
	Cell[] offered = new Cell[4]
	Int count = 0
	If brothelCell
		offered[0] = brothelCell
		count = 1
	EndIf
	Actor player = Game.GetPlayer()
	Bool[] taken = new Bool[11]
	While count < MaxScoutBrothels
		Int best = -1
		Float bestDistance = 0.0
		Int b = 0
		While b < MaxUserBrothels
			If brothelCells[b] && brothelCells[b] != brothelCell && !taken[b]
				Float distance = 1000000000.0
				ObjectReference frontDoor = OutsideDoorOf(brothelCells[b])
				If frontDoor && player.GetWorldSpace() && player.GetWorldSpace() == frontDoor.GetWorldSpace()
					distance = player.GetDistance(frontDoor)
				EndIf
				If best < 0 || distance < bestDistance
					best = b
					bestDistance = distance
				EndIf
			EndIf
			b += 1
		EndWhile
		If best < 0
			Return offered
		EndIf
		taken[best] = True
		offered[count] = brothelCells[best]
		count += 1
	EndWhile
	Return offered
EndFunction

Function PlayerScouts(Actor npc, Bool forDebt = True)
	Actor player = Game.GetPlayer()
	If !npc || npc.IsDead() || workers.Find(npc) >= 0
		Return
	EndIf
	If (forDebt && !ScoutingOn()) || (!forDebt && !RecruitingOn())
		Return
	EndIf
	If IsInDeal(player) || InScene(player) || IsInDeal(npc) || InScene(npc)
		Debug.Notification("$SNB_PlayerBusy")
		Return
	EndIf
	Int debt = 0
	If forDebt
		debt = LedgerDebt(npc)
		If debt <= 0
			UntagDebtor(npc)
			Return
		EndIf
	EndIf
	If workerCount >= MaxWorkers
		Debug.Notification("$SNB_WorkerListFull")
		Return
	EndIf
	Cell[] offered = BrothelsOnOffer()
	Int count = 0
	While count < offered.Length && offered[count]
		count += 1
	EndWhile
	If count == 0
		Return
	EndIf
	AcquirePlayerTalk()
	String p = player.GetDisplayName()
	String n = npc.GetDisplayName()
	Bool willAccept
	String terms
	String purpose
	String situation
	String theme
	If forDebt
		String creditor = StorageUtil.GetStringValue(npc, LedgerCreditorKey)
		String owedTo = ""
		If creditor != ""
			owedTo = " to " + creditor
		EndIf
		willAccept = Utility.RandomInt(1, 100) <= GetModSettingInt("iScoutAccept:General")
		Int share = ScoutDebtShare()
		terms = HisOf(npc) + " share of what every customer pays would go to paying off the debt"
		If share < 100
			terms = share + "% of " + HisOf(npc) + " share of what every customer pays would go to paying off the debt"
		EndIf
		purpose = " to pay off the " + debt + " gold " + HeOf(npc) + " owes"
		situation = n + " owes " + debt + " gold" + owedTo + " and has no means to pay it. "
		theme = p + " offers " + n + " work at a brothel to pay off a debt"
	Else
		willAccept = Utility.RandomInt(1, 100) <= GetModSettingInt("iRecruitAccept:General")
		terms = n + " would keep " + HisOf(npc) + " share of what every customer pays, and could stop whenever " + HeOf(npc) + " likes"
		purpose = ", selling " + HisOf(npc) + " company for gold"
		situation = n + " owes nobody anything and has a life of " + HisOf(npc) + " own. "
		theme = p + " offers " + n + " work at a brothel"
	EndIf
	Int picked = ChoiceUnavailable
	Cell dest = offered[0]
	If ChoicesReady()
		String[] intents
		String knows
		If count == 1
			intents = new String[3]
			If forDebt
				intents[0] = "offer " + n + " work at " + BrothelPlace(dest) + purpose + ", kindly, as a way out"
			Else
				intents[0] = "offer " + n + " work at " + BrothelPlace(dest) + purpose + ", temptingly, as easy money"
			EndIf
			intents[1] = "offer " + n + " work at " + BrothelPlace(dest) + purpose + ", bluntly, as plain business"
			intents[2] = "say it was nothing after all"
			knows = p + " knows " + BrothelPlace(dest) + ", where workers sell their company for gold"
		Else
			intents = Utility.CreateStringArray(count + 1)
			knows = p + " knows " + count + " brothels where workers sell their company for gold: "
			Int i = 0
			While i < count
				intents[i] = "offer " + n + " work at " + BrothelPlace(offered[i]) + purpose
				If i > 0
					knows += ", "
				EndIf
				knows += BrothelPlace(offered[i])
				i += 1
			EndWhile
			intents[count] = "say it was nothing after all"
		EndIf
		picked = AskPlayer(npc, theme, situation + knows + ", and offers " + n + " work there: " + terms + ".", \
			intents, ChoicesTagScout, -1, True, True, ScoutAnswer(npc, willAccept, forDebt))
		If count > 1 && picked != ChoiceUnavailable
			If picked >= 0 && picked < count
				dest = offered[picked]
				picked = 0
			Else
				picked = ChoiceLeft
			EndIf
		EndIf
	EndIf
	If picked == ChoiceUnavailable
		; Without the choices menu the player's offer, to the current brothel, is narrated and the NPC answers it.
		picked = 0
		CustomerReacts(npc, situation + p + " offers " + n + " work at " + BrothelPlace(dest) \
			+ ", where workers sell their company for gold: " + terms + "." + ScoutAnswer(npc, willAccept, forDebt) + " " + n + " answers in a few words.")
	EndIf
	ReleaseTalk()
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Scouting (debt " + forDebt + "): " + p + " to " + n + " (owes " + debt + "), pick " + picked + " for " + dest.GetName() + ", rolled " + willAccept)
	EndIf
	If picked < 0 || picked > 1
		Return
	EndIf
	If !willAccept
		Debug.Notification(Phrase("scoutDeclinedBefore", "") + n + Phrase("scoutDeclinedAfter", " turned the offer down."))
		Return
	EndIf
	If workers.Find(npc) >= 0 || workerCount >= MaxWorkers || brothelCells.Find(dest) < 0
		Return
	EndIf
	RegisterWorker(npc)
	UntagDebtor(npc)
	ShowWorkerCount()
	If forDebt
		StorageUtil.SetIntValue(npc, ScoutedKey, 1)
		SkyrimNetApi.RegisterPersistentEvent(n + " agreed to " + p + "'s offer to work at " + BrothelPlace(dest) + " to pay off " + HisOf(npc) \
			+ " debt of " + debt + " gold: " + terms + ".", npc, player)
	Else
		StorageUtil.SetIntValue(npc, ScoutedKey, ScoutedFree)
		SkyrimNetApi.RegisterPersistentEvent(n + " agreed to " + p + "'s offer to work at " + BrothelPlace(dest) + ", of " + HisOf(npc) \
			+ " own free will: " + terms + ".", npc, player)
	EndIf
	Debug.Notification(Phrase("scoutAcceptedBefore", "") + n + Phrase("scoutAcceptedAfter", " agreed to work at the brothel."))
	SendScoutToBrothel(npc, dest)
EndFunction

; "the brothel in Riften Bunkhouse", or "the brothel" for a cell with no name.
String Function BrothelPlace(Cell place)
	If place && place.GetName() != ""
		Return "the brothel in " + place.GetName()
	EndIf
	Return "the brothel"
EndFunction

Int Function ScoutDebtShare()
	Int share = GetModSettingInt("iScoutDebtShare:General")
	If share < 0
		Return 0
	ElseIf share > 100
		Return 100
	EndIf
	Return share
EndFunction

; A brothel's waiting spot and front door (both sides): the current brothel's are in the script,
; the others' on their cells (SaveSlot). None when the player has not been there since it was set up.
ObjectReference Function BrothelMarkerOf(Cell place)
	If place == brothelCell
		Return brothelMarker
	EndIf
	Return StorageUtil.GetFormValue(place, "SNB_Marker") as ObjectReference
EndFunction

ObjectReference Function InsideDoorOf(Cell place)
	If place == brothelCell
		Return insideDoor
	EndIf
	Return StorageUtil.GetFormValue(place, "SNB_InsideDoor") as ObjectReference
EndFunction

ObjectReference Function OutsideDoorOf(Cell place)
	If place == brothelCell
		Return outsideDoor
	EndIf
	Return StorageUtil.GetFormValue(place, "SNB_OutsideDoor") as ObjectReference
EndFunction

; Sends the new worker to the brothel picked: already there, they stay; otherwise they walk to its
; waiting spot, and one out of the player's sight is moved in (ScoutTick).
Function SendScoutToBrothel(Actor npc, Cell dest)
	; The brothel they work at is kept on them: ReturnStrayScouts sends them back there.
	StorageUtil.SetFormValue(npc, ScoutHomeKey, dest)
	If npc.GetParentCell() == dest
		HoldScoutInBrothel(npc, dest)
		Return
	EndIf
	Int slot = scoutsWalking.Find(npc)
	If slot < 0
		slot = scoutsWalking.Find(None)
	EndIf
	If slot < 0
		Return
	EndIf
	scoutsWalking[slot] = npc
	scoutsTo[slot] = dest
	ObjectReference marker = BrothelMarkerOf(dest)
	If marker
		PO3_SKSEFunctions.SetLinkedRef(npc, marker, VisitLink())
		ActorUtil.AddPackageOverride(npc, VisitTravelPackage(), 60)
		npc.EvaluatePackage()
	EndIf
	RegisterForSingleUpdateGameTime(VisitorTickHours)
EndFunction

Bool Function ScoutsWalking()
	Int i = 0
	While scoutsWalking && i < scoutsWalking.Length
		If scoutsWalking[i]
			Return True
		EndIf
		i += 1
	EndWhile
	Return False
EndFunction

; Every VisitorTickHours while scouted workers are on their way: one in their brothel (or at its
; front door) is held there; one the player cannot see is moved in through the front door. A
; brothel the player has not been in since it was set up has no door known yet: the worker is
; moved in once the player has been there.
Function ScoutTick()
	If GateOpen()
		ReturnStrayScouts()
	EndIf
	If !ScoutsWalking()
		Return
	EndIf
	Actor player = Game.GetPlayer()
	If brothelCell && player.GetParentCell() == brothelCell && GateOpen()
		FindBrothelDoors()
	EndIf
	Int i = 0
	While i < scoutsWalking.Length
		Actor npc = scoutsWalking[i]
		Cell dest = scoutsTo[i]
		If npc
			If npc.IsDead() || workers.Find(npc) < 0 || !dest || brothelCells.Find(dest) < 0
				StopScoutWalk(i)
			ElseIf npc.GetParentCell() == dest
				scoutsWalking[i] = None
				HoldScoutInBrothel(npc, dest)
			Else
				ObjectReference marker = BrothelMarkerOf(dest)
				ObjectReference inside = InsideDoorOf(dest)
				ObjectReference outside = OutsideDoorOf(dest)
				If inside || marker
					Bool atDoor = outside && npc.GetWorldSpace() && npc.GetWorldSpace() == outside.GetWorldSpace() \
						&& npc.GetDistance(outside) < DoorReachDistance
					If atDoor || !npc.Is3DLoaded()
						If inside
							npc.MoveTo(inside)
						Else
							npc.MoveTo(marker)
						EndIf
						scoutsWalking[i] = None
						HoldScoutInBrothel(npc, dest)
					ElseIf marker && npc.GetLinkedRef(VisitLink()) != marker
						; The waiting spot was placed after they set off.
						PO3_SKSEFunctions.SetLinkedRef(npc, marker, VisitLink())
						ActorUtil.AddPackageOverride(npc, VisitTravelPackage(), 60)
						npc.EvaluatePackage()
					EndIf
				EndIf
			EndIf
		EndIf
		i += 1
	EndWhile
EndFunction

Function StopScoutWalk(Int slot)
	Actor npc = scoutsWalking[slot]
	scoutsWalking[slot] = None
	scoutsTo[slot] = None
	If npc
		ActorUtil.RemovePackageOverride(npc, VisitTravelPackage())
		PO3_SKSEFunctions.SetLinkedRef(npc, None, VisitLink())
		npc.EvaluatePackage()
	EndIf
EndFunction

String Property ScoutHomeKey = "SNB_ScoutHome" AutoReadOnly

; Whether any registered worker was scouted (they are looked after on the visitors' timer).
Bool Function HasScouts()
	Int i = 0
	While i < workerCount
		If workers[i] && StorageUtil.GetIntValue(workers[i], ScoutedKey) > 0
			Return True
		EndIf
		i += 1
	EndWhile
	Return False
EndFunction

; A scouted worker belongs in their brothel. One found outside every brothel (their hold was lost,
; another mod or their own day took them away, the brothel they worked at was closed) is sent back:
; to their own brothel, or to the current one when theirs is gone or was never recorded (workers
; scouted before 0.4.7). Not while they are with a customer, already on the way, or following the
; player; ScoutTick then walks them in, or moves them in through the door when out of sight.
Function ReturnStrayScouts()
	If !brothelCells || BrothelCount() == 0
		Return
	EndIf
	Int i = 0
	While i < workerCount
		Actor npc = workers[i]
		If npc && StorageUtil.GetIntValue(npc, ScoutedKey) > 0 && !npc.IsDead() && scoutsWalking.Find(npc) < 0 				&& !IsInDeal(npc) && !InScene(npc) && !IsFollower(npc) && brothelCells.Find(npc.GetParentCell()) < 0
			Cell home = StorageUtil.GetFormValue(npc, ScoutHomeKey) as Cell
			If !home || brothelCells.Find(home) < 0
				home = brothelCell
			EndIf
			If home
				If GetModSettingBool("bDebugLog:General")
					DebugLog("Scouting: " + npc.GetDisplayName() + " is away from the brothels; sent back to " + home.GetName())
				EndIf
				SendScoutToBrothel(npc, home)
			EndIf
		EndIf
		i += 1
	EndWhile
EndFunction

; In the brothel: the worker stays there instead of going back to their day.
Function HoldScoutInBrothel(Actor npc, Cell place)
	SettleScout(npc)
	If Game.GetPlayer().GetParentCell() == place
		Debug.Notification(Phrase("scoutArrivedBefore", "") + npc.GetDisplayName() + Phrase("scoutArrivedAfter", " has come to work at the brothel."))
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Scouting: " + npc.GetDisplayName() + " is at " + place.GetName())
	EndIf
EndFunction

; Like the brothel's hired workers: moves about the brothel (sits, eats, sleeps in a free bed at
; night) around where they are, rather than standing at the visitors' waiting spot, which is
; wherever the player stood on coming in, often by the front door.
Function SettleScout(Actor npc)
	ActorUtil.RemovePackageOverride(npc, VisitTravelPackage())
	ActorUtil.RemovePackageOverride(npc, VisitWaitPackage())
	PO3_SKSEFunctions.SetLinkedRef(npc, None, VisitLink())
	ActorUtil.RemovePackageOverride(npc, OldSandboxPackage())
	ActorUtil.AddPackageOverride(npc, ScoutSandboxPackage(), 60)
	npc.EvaluatePackage()
EndFunction

; The brothel's own sandbox (0x837): Skyrim's DefaultSandboxCurrentLocation1024 with sleeping off,
; as the customers and hired workers have it on their records, so nobody goes to bed in a brothel
; that is open at all hours. 0.4.7 and earlier used the vanilla one (OldSandboxPackage), which let
; them sleep there at night.
Package Function ScoutSandboxPackage()
	Return Game.GetFormFromFile(0x837, PluginName) as Package
EndFunction

Package Function OldSandboxPackage()
	Return Game.GetFormFromFile(0x0BFB6B, "Skyrim.esm") as Package
EndFunction

; On every load: scouted workers already in their brothel move about it, also those that 0.4.1
; left standing at the waiting spot.
Function SettleScouts()
	Int i = 0
	While i < workerCount
		Actor npc = workers[i]
		If npc && StorageUtil.GetIntValue(npc, ScoutedKey) > 0 && scoutsWalking.Find(npc) < 0 && brothelCells.Find(npc.GetParentCell()) >= 0
			SettleScout(npc)
		EndIf
		i += 1
	EndWhile
EndFunction

; A scouted worker is no longer a worker: back to their own day.
Function ForgetScout(Actor npc)
	If StorageUtil.GetIntValue(npc, ScoutedKey) == 0
		Return
	EndIf
	StorageUtil.UnsetIntValue(npc, ScoutedKey)
	StorageUtil.UnsetFormValue(npc, ScoutHomeKey)
	Int slot = -1
	If scoutsWalking
		slot = scoutsWalking.Find(npc)
	EndIf
	If slot >= 0
		scoutsWalking[slot] = None
		scoutsTo[slot] = None
	EndIf
	ActorUtil.RemovePackageOverride(npc, VisitTravelPackage())
	ActorUtil.RemovePackageOverride(npc, VisitWaitPackage())
	ActorUtil.RemovePackageOverride(npc, ScoutSandboxPackage())
	ActorUtil.RemovePackageOverride(npc, OldSandboxPackage())
	PO3_SKSEFunctions.SetLinkedRef(npc, None, VisitLink())
	npc.EvaluatePackage()
EndFunction

; After a customer: a share of what the scouted worker kept goes to the debt. The gold leaves the
; worker; when the player is the creditor, it comes to the player.
Function RepayFromSale(Actor worker, Int kept)
	If !ledgerPresent || kept <= 0 || StorageUtil.GetIntValue(worker, ScoutedKey) != 1
		Return
	EndIf
	Int debt = LedgerDebt(worker)
	If debt <= 0
		Return
	EndIf
	Int repay = kept * ScoutDebtShare() / 100
	If repay > debt
		repay = debt
	EndIf
	If repay <= 0
		Return
	EndIf
	Form gold = Game.GetFormFromFile(0x00000F, "Skyrim.esm")
	worker.RemoveItem(gold, repay, True)
	Actor player = Game.GetPlayer()
	String creditor = StorageUtil.GetStringValue(worker, LedgerCreditorKey)
	If creditor != "" && creditor == player.GetDisplayName()
		player.AddItem(gold, repay, True)
	EndIf
	StorageUtil.AdjustIntValue(worker, ScoutRepaidKey, repay)
	Int left = debt - repay
	String n = worker.GetDisplayName()
	If left > 0
		SkyrimNetApi.RegisterPersistentEvent(n + " paid " + repay + " gold of " + HisOf(worker) + " debt out of tonight's earnings and still owes " \
			+ left + " gold.", worker, None)
		Debug.Notification(Phrase("scoutRepaidBefore", "") + n + Phrase("scoutRepaidMiddle", ": repaid ") + repay \
			+ Phrase("scoutRepaidLeft", " gold, still owes ") + left + Phrase("scoutRepaidAfter", " gold."))
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Scouting: " + n + " repaid " + repay + " of " + debt)
	EndIf
	Int handle = ModEvent.Create("IOULedger_PayDebt")
	If handle
		ModEvent.PushForm(handle, worker)
		ModEvent.PushInt(handle, repay)
		ModEvent.Send(handle)
	EndIf
EndFunction

; The debt is gone: the worker stays, or quits when the MCM says so.
Function DebtPaidOff(Actor worker)
	StorageUtil.SetIntValue(worker, ScoutedKey, 2)
	String n = worker.GetDisplayName()
	Bool quits = GetModSettingBool("bScoutQuitWhenPaid:General")
	If quits
		SkyrimNetApi.RegisterPersistentEvent(n + " has paid off " + HisOf(worker) + " whole debt with " + HisOf(worker) \
			+ " earnings at the brothel, owes nothing any more, and has stopped working there.", worker, None)
		Debug.Notification(Phrase("scoutQuitBefore", "") + n + Phrase("scoutQuitAfter", " has paid off the debt and leaves the brothel."))
		Int index = workers.Find(worker)
		If index >= 0
			RemoveWorkerAt(index)
			ShowWorkerCount()
		EndIf
	Else
		SkyrimNetApi.RegisterPersistentEvent(n + " has paid off " + HisOf(worker) + " whole debt with " + HisOf(worker) \
			+ " earnings at the brothel and owes nothing any more, and keeps working there.", worker, None)
		Debug.Notification(Phrase("scoutPaidBefore", "") + n + Phrase("scoutPaidAfter", " has paid off the debt."))
	EndIf
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Scouting: " + n + " paid off the debt, quits " + quits)
	EndIf
EndFunction

; ---------------------------------------------------------------------------------------------
; Banned customers
; ---------------------------------------------------------------------------------------------

; The player bans someone from the brothels by talking to them: (Ban from the brothel), and lifts it
; the same way. A banned NPC is never a customer in any brothel (IsFreeCustomer), never visits from
; town (CanVisit), and is not offered the player's own (Offer your company) topic (a condition on
; it). The ban is BannedFaction membership, kept in the save; SNB_Banned (on no form) lists them for
; the MCM. One of the brothel's own customers who is banned is replaced (SyncCustomersLocked).

Int Property BannedFactionID = 0x838 AutoReadOnly
Int Property PlayerBanTalkID = 0x839 AutoReadOnly
Int Property BanTopicID = 0x83B AutoReadOnly
Int Property UnbanTopicID = 0x83E AutoReadOnly
String Property BannedKey = "SNB_Banned" AutoReadOnly

Faction Function BannedFaction()
	Return Game.GetFormFromFile(BannedFactionID, PluginName) as Faction
EndFunction

Bool Function IsBanned(Actor akActor)
	Return akActor && akActor.IsInFaction(BannedFaction())
EndFunction

Function BanTopicChosen(Actor npc)
	If !npc || IsBanned(npc)
		Return
	EndIf
	npc.AddToFaction(BannedFaction())
	StorageUtil.FormListAdd(None, BannedKey, npc, False)
	Debug.Notification(Phrase("bannedbefore", "") + npc.GetDisplayName() + Phrase("bannedafter", " is banned from the brothel."))
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Banned: " + npc.GetDisplayName())
	EndIf
	; A deal in flight with them as the customer falls through (the gold goes back).
	Int slot = 0
	While slot < DealSlots
		If dealStates[slot] != DealFree && dealCustomers[slot] == npc
			ReleaseDeal(slot)
		EndIf
		slot += 1
	EndWhile
	; A visitor goes home.
	Int i = 0
	While visitors && i < MaxVisitors
		If visitors[i] == npc
			ReleaseVisitor(i)
		EndIf
		i += 1
	EndWhile
	; One of the brothel's own customers leaves and another takes their place.
	If customers.Find(npc) >= 0
		SyncCounts()
	EndIf
EndFunction

Function UnbanTopicChosen(Actor npc)
	If !npc || !IsBanned(npc)
		Return
	EndIf
	LiftBan(npc)
EndFunction

Function LiftBan(Actor npc)
	npc.RemoveFromFaction(BannedFaction())
	StorageUtil.FormListRemove(None, BannedKey, npc, True)
	Debug.Notification(Phrase("unbannedbefore", "") + npc.GetDisplayName() + Phrase("unbannedafter", " may come to the brothel again."))
	If GetModSettingBool("bDebugLog:General")
		DebugLog("Ban lifted: " + npc.GetDisplayName())
	EndIf
EndFunction

; The MCM's ban list, refilled when a page is shown (OnPageSelect), as the worker list is.
String[] bannedMenuNames
Actor[] bannedMenuActors

Function RefreshBannedMenu()
	Form[] stored = StorageUtil.FormListToArray(None, BannedKey)
	Int count = 0
	Int i = 0
	While i < stored.Length
		Actor one = stored[i] as Actor
		If one && IsBanned(one)
			count += 1
		EndIf
		i += 1
	EndWhile
	If count == 0
		bannedMenuNames = new String[1]
		bannedMenuNames[0] = "$SNB_None"
		bannedMenuActors = new Actor[1]
	Else
		bannedMenuNames = Utility.CreateStringArray(count)
		bannedMenuActors = PapyrusUtil.ActorArray(count)
		Int n = 0
		i = 0
		While i < stored.Length
			Actor one = stored[i] as Actor
			If one && IsBanned(one)
				bannedMenuNames[n] = one.GetDisplayName()
				bannedMenuActors[n] = one
				n += 1
			EndIf
			i += 1
		EndWhile
	EndIf
	SetMenuOptions("sBannedPick:General", bannedMenuNames, bannedMenuNames)
	If bannedMenuNames.Find(GetModSettingString("sBannedPick:General")) < 0
		SetModSettingString("sBannedPick:General", bannedMenuNames[0])
	EndIf
EndFunction

; MCM button: lifts the ban of the one picked in the ban list.
Function LiftPickedBan()
	Int index = -1
	If bannedMenuNames
		index = bannedMenuNames.Find(GetModSettingString("sBannedPick:General"))
	EndIf
	If index >= 0 && index < bannedMenuActors.Length && bannedMenuActors[index]
		LiftBan(bannedMenuActors[index])
	EndIf
	RefreshBannedMenu()
	RefreshMenu()
EndFunction
