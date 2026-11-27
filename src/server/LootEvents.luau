-- Server-side signals between the loot scripts (Loot.server owns all loose loot):
--   LootEvents.SpawnLoose:Fire(position: Vector3, velocity: Vector3, rarity: number,
--       rammer: Player?, reservedSeconds: number?)
--     A loose part crate appears at position (flying at velocity), e.g. tipped off a truck cart or
--     spilled by a runaway cart. Only rammer can pick it up for reservedSeconds, then anyone can.
--     Truck.server fires it; Loot.server listens (SpawnLoose.Event) and treats it like cargo
--     knocked off a car.
return {
	SpawnLoose = Instance.new("BindableEvent"),
}
