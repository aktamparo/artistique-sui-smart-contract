module artistique::art_badge_contest {
    use std::string::String;
    use std::option::{Self, Option};
    use sui::object::{Self, UID, ID};
    use sui::transfer;
    use sui::tx_context::TxContext;
    use sui::event;

    // ================== Error Codes ==================
    const EContestClosed: u64 = 2;
    const ENotJudge: u64 = 3;
    const EJudgeCannotSubmit: u64 = 4;
    const EArtistAlreadySubmitted: u64 = 5;
    const ENftAlreadySubmitted: u64 = 6;
    const EWinnerAlreadySelected: u64 = 7;
    const ESubmissionNotInContest: u64 = 8;
    const EJudgeAlreadyAdded: u64 = 9;

    // ================== Structs ==================

    /// Admin capability granted to the deployer.
    public struct AdminCap has key, store {
        id: UID,
    }

    /// The Contest object (Shared).
    public struct Contest has key {
        id: UID,
        title: String,
        description: String,
        admin: address,
        judges: vector<address>,
        /// Tracks artists who have already submitted to this contest
        submitted_artists: vector<address>,
        /// Tracks all NFT object IDs submitted to prevent duplicates
        submitted_nfts: vector<ID>,
        /// Stores the Submission ID of the chosen winner
        winner_submission_id: Option<ID>,
        is_closed: bool,
    }

    /// The Submission object (Shared or owned, here we make it shared for easy reading).
    public struct Submission has key {
        id: UID,
        contest_id: ID,
        artist: address,
        nft_object_id: ID,
        nft_metadata_ref: String,
    }

    /// The Badge object given to the winner. 
    /// Lacks the `store` ability, making it soulbound / non-transferable.
    public struct Badge has key {
        id: UID,
        contest_id: ID,
        artist: address,
        badge_title: String,
    }

    // ================== Events ==================

    public struct ContestCreated has copy, drop {
        contest_id: ID,
        title: String,
    }

    public struct JudgeAdded has copy, drop {
        contest_id: ID,
        judge: address,
    }

    public struct ArtworkSubmitted has copy, drop {
        submission_id: ID,
        contest_id: ID,
        artist: address,
        nft_object_id: ID,
    }

    public struct WinnerSelected has copy, drop {
        contest_id: ID,
        submission_id: ID,
        artist: address,
    }

    public struct BadgeMinted has copy, drop {
        badge_id: ID,
        contest_id: ID,
        artist: address,
    }

    // ================== Initialization ==================

    fun init(ctx: &mut TxContext) {
        // Grant AdminCap to the module deployer
        transfer::public_transfer(
            AdminCap { id: object::new(ctx) }, 
            tx_context::sender(ctx)
        );
    }

    // ================== Public Entry Functions ==================

    /// Create a new open contest (Admin only).
    public entry fun create_contest(
        _admin_cap: &AdminCap,
        title: String,
        description: String,
        ctx: &mut TxContext
    ) {
        let contest_uid = object::new(ctx);
        let contest_id = object::uid_to_inner(&contest_uid);

        let contest = Contest {
            id: contest_uid,
            title,
            description,
            admin: tx_context::sender(ctx),
            judges: vector::empty(),
            submitted_artists: vector::empty(),
            submitted_nfts: vector::empty(),
            winner_submission_id: option::none(),
            is_closed: false,
        };

        event::emit(ContestCreated {
            contest_id,
            title,
        });

        // Share the contest so artists and judges can interact with it
        transfer::share_object(contest);
    }

    /// Add a judge to a contest (Admin only).
    public entry fun add_judge(
        _admin_cap: &AdminCap,
        contest: &mut Contest,
        judge: address,
        _ctx: &mut TxContext
    ) {
        assert!(!contest.is_closed, EContestClosed);
        assert!(!vector::contains(&contest.judges, &judge), EJudgeAlreadyAdded);

        vector::push_back(&mut contest.judges, judge);

        event::emit(JudgeAdded {
            contest_id: object::id(contest),
            judge,
        });
    }

    /// Submit an NFT reference to the contest.
    public entry fun submit_nft(
        contest: &mut Contest,
        nft_object_id: ID,
        nft_metadata_ref: String,
        ctx: &mut TxContext
    ) {
        let sender = tx_context::sender(ctx);

        assert!(!contest.is_closed, EContestClosed);
        // Ensure sender is not a judge
        assert!(!vector::contains(&contest.judges, &sender), EJudgeCannotSubmit);
        // Ensure artist hasn't submitted yet
        assert!(!vector::contains(&contest.submitted_artists, &sender), EArtistAlreadySubmitted);
        // Ensure this specific NFT hasn't been submitted yet
        assert!(!vector::contains(&contest.submitted_nfts, &nft_object_id), ENftAlreadySubmitted);

        let submission_uid = object::new(ctx);
        let submission_id = object::uid_to_inner(&submission_uid);
        let contest_id = object::id(contest);

        let submission = Submission {
            id: submission_uid,
            contest_id,
            artist: sender,
            nft_object_id,
            nft_metadata_ref,
        };

        // Update contest state to prevent duplicates
        vector::push_back(&mut contest.submitted_artists, sender);
        vector::push_back(&mut contest.submitted_nfts, nft_object_id);

        event::emit(ArtworkSubmitted {
            submission_id,
            contest_id,
            artist: sender,
            nft_object_id,
        });

        // Share the submission so judges can read it easily
        transfer::share_object(submission);
    }

    /// Select a winner and mint the soulbound badge (Judges only).
    public entry fun select_winner(
        contest: &mut Contest,
        submission: &Submission,
        badge_title: String,
        ctx: &mut TxContext
    ) {
        let sender = tx_context::sender(ctx);
        let contest_id = object::id(contest);

        assert!(!contest.is_closed, EContestClosed);
        assert!(option::is_none(&contest.winner_submission_id), EWinnerAlreadySelected);
        assert!(vector::contains(&contest.judges, &sender), ENotJudge);
        assert!(submission.contest_id == contest_id, ESubmissionNotInContest);

        let submission_id = object::id(submission);

        // Mark contest as closed and record the winner
        option::fill(&mut contest.winner_submission_id, submission_id);
        contest.is_closed = true;

        event::emit(WinnerSelected {
            contest_id,
            submission_id,
            artist: submission.artist,
        });

        // Mint the non-transferable Badge directly to the winning artist
        let badge_uid = object::new(ctx);
        let badge_id = object::uid_to_inner(&badge_uid);
        let badge = Badge {
            id: badge_uid,
            contest_id,
            artist: submission.artist,
            badge_title,
        };

        event::emit(BadgeMinted {
            badge_id,
            contest_id,
            artist: submission.artist,
        });

        // Transfer the soulbound badge to the winner
        transfer::transfer(badge, submission.artist);
    }
}