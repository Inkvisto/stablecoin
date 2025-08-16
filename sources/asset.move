module creator::usdt {
    use cedra_framework::fungible_asset::{Self, TransferRef, Metadata};
    use cedra_framework::object::{Self, Object};
    use cedra_framework::primary_fungible_store;
    use std::signer;
    use std::string::utf8;
    use std::math64;

    /// the caller must be authorized
    const EUNAUTHORIZED: u64 = 1;

    const ASSET_NAME: vector<u8> = b"usdt";
    const ASSET_SYMBOL: vector<u8> = b"USDT";

    const DECIMALS: u64 = 8;

    #[resource_group_member(group = cedra_framework::object::ObjectGroup)]
    /// Resource to control the transfer ref of fungible assets.
    struct Info has key {
        authorized_caller_addr: address,
        transfer_ref: TransferRef
    }

    #[event]
    struct AuthorizedCallerUpdateEvent has drop, store {
        old_authorized_caller: address,
        new_authorized_caller: address
    }

    /// Initialize metadata object and store the refs.
    fun init_module(deployer: &signer) {
        let deployer_addr = signer::address_of(deployer);
        let constructor_ref = &object::create_named_object(deployer, ASSET_SYMBOL);
        primary_fungible_store::create_primary_store_enabled_fungible_asset(
            constructor_ref,
            std::option::none(),
            utf8(ASSET_NAME),
            utf8(ASSET_SYMBOL),
            DECIMALS as u8,
            utf8(b"https://super.asset/logo.png"),
            utf8(b"http://super.asset"),
        );

        fungible_asset::mint_to(
            &fungible_asset::generate_mint_ref(constructor_ref),
            std::primary_fungible_store::ensure_primary_store_exists(deployer_addr, get_metadata()),
            1_000_000_000 * (math64::pow(10, DECIMALS)) // mint 1b SUPERASSET to @creator
        );

        move_to(
            &object::generate_signer(constructor_ref),
            Info { 
                authorized_caller_addr: deployer_addr,
                transfer_ref: fungible_asset::generate_transfer_ref(constructor_ref) 
            },
        );
    }

    /// Transfer tokens from one account to another
    public entry fun transfer(sender: &signer, to: address, amount: u64) {
        let asset = get_metadata();
        let fa = primary_fungible_store::withdraw(sender, asset, amount);
        primary_fungible_store::deposit(to, fa);
    }

    /// Update the authorized caller for the transfer ref
    public entry fun update_authorized_caller(
        authorized_caller: &signer,
        new_authorized_caller: address,
    ) acquires Info {
        let info = borrow_global_mut<Info>(object::object_address(&get_metadata()));
        let old_authorized_caller = info.authorized_caller_addr;
        assert!(signer::address_of(authorized_caller) == old_authorized_caller, EUNAUTHORIZED);
        info.authorized_caller_addr = new_authorized_caller;
        std::event::emit(AuthorizedCallerUpdateEvent { old_authorized_caller, new_authorized_caller });
    }

    /// This validates that the signer is the authorized caller from Info resource before performing the transfer
    public entry fun authorized_transfer(
        authorized_caller: address,
        from: address,
        to: address,
        amount: u64
    ) acquires Info {
        let info = borrow_global<Info>(object::object_address(&get_metadata()));
        assert!(authorized_caller == info.authorized_caller_addr, EUNAUTHORIZED);
        
        primary_fungible_store::transfer_with_ref(
            &info.transfer_ref,
            from,
            to,
            amount
        );
    }

    #[view]
    /// Return the address of the managed fungible asset that's created when this module is deployed.
    public fun get_metadata(): Object<Metadata> {
        let asset_address = object::create_object_address(&@creator, ASSET_SYMBOL);
        object::address_to_object<Metadata>(asset_address)
    }

    #[view]
    /// Return the authorized caller address for the transfer ref.
    public fun get_authorized_caller(): address acquires Info {
        let asset_addr = object::object_address(&get_metadata());
        borrow_global<Info>(asset_addr).authorized_caller_addr
    }

    #[test_only]
    use cedra_framework::account;

    #[test_only]
    use cedra_framework::cedra_coin::{Self, CedraCoin};

    #[test_only]
    use cedra_framework::coin;

    #[test_only]
    fun setup() {
        let cedra_framework = account::create_account_for_test(@cedra_framework);
        let dev = &account::create_account_for_test(@creator);
        let alice = &account::create_account_for_test(@123);
        let bob = &account::create_account_for_test(@456);
        
        let (cedra_coin_burn_cap, cedra_coin_mint_cap) = 
            cedra_coin::initialize_for_test(&cedra_framework);
        
        coin::register<CedraCoin>(dev);
        coin::register<CedraCoin>(alice);
        coin::register<CedraCoin>(bob);
        
        account::create_account_for_test(@dev);
        account::create_account_for_test(@123);
        account::create_account_for_test(@456);
        
        cedra_coin::mint(
            &cedra_framework,
            @123,
            100_000_000_000 * DECIMALS
        );
        cedra_coin::mint(
            &cedra_framework,
            @456,
            100_000_000_000 * DECIMALS
        );
        
        // destroy caps
        coin::destroy_mint_cap<CedraCoin>(cedra_coin_mint_cap);
        coin::destroy_burn_cap<CedraCoin>(cedra_coin_burn_cap);

        init_module(dev);
    }

    #[test(dev = @creator, alice = @123, bob = @456)]
    fun test_authorized_transfer(dev: &signer, alice: &signer, bob: &signer) acquires Info {
        setup();

        // @dev trasnfers 1_000_000 SUPERASSET to @123 using the transfer ref
        authorized_transfer(
            dev,
            @dev,
            @123,
            1_000_000 * (math64::pow(10, DECIMALS))
        );

        // @dev assigns @123 as the authorized caller
        update_authorized_caller(dev, @123);

        // @123 transfers 1_000_000 SUPERASSET from @dev to @456 using the transfer ref
        authorized_transfer(
            alice,
            @dev,
            @456,
            1_000_000 * (math64::pow(10, DECIMALS))
        );

        // @123 assigns @456 as the authorized caller
        update_authorized_caller(alice, @456);

        // @456 transfers 1_000_000 SUPERASSET from @123 to @dev using the transfer ref
        authorized_transfer(
            bob,
            @123,
            @dev,
            1_000_000 * (math64::pow(10, DECIMALS))
        );
    }

    #[test(dev = @dev, alice = @123, bob = @456)]
    #[expected_failure(abort_code = EUNAUTHORIZED)]
    fun test_unauthorized_transfer(dev: &signer, _alice: &signer, bob: &signer) acquires Info {
        setup();

        // @dev assigns @123 as the authorized caller
        update_authorized_caller(dev, @123);

        // @456 attempts to transfer 1_000_000 SUPERASSET from @dev to @123 using the transfer ref
        authorized_transfer(
            bob,
            @dev,
            @123,
            1_000_000 * (math64::pow(10, DECIMALS))
        );
    }
}
