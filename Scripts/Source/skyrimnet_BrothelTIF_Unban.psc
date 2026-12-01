Scriptname skyrimnet_BrothelTIF_Unban extends TopicInfo Hidden
{Fragment of the player's topic skyrimnet_Brothel_UnbanTopic: lifts this NPC's ban from the brothels.}

Function Fragment_0(ObjectReference akSpeakerRef)
	(GetOwningQuest() as skyrimnet_Brothel).UnbanTopicChosen(akSpeakerRef as Actor)
EndFunction
