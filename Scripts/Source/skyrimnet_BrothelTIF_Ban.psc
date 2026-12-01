Scriptname skyrimnet_BrothelTIF_Ban extends TopicInfo Hidden
{Fragment of the player's topic skyrimnet_Brothel_BanTopic: bans this NPC from the brothels as a customer.}

Function Fragment_0(ObjectReference akSpeakerRef)
	(GetOwningQuest() as skyrimnet_Brothel).BanTopicChosen(akSpeakerRef as Actor)
EndFunction
