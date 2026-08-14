/*
    Challenge: Implement a Secure Fund Transfer Function

    In this challenge, you will implement a PostgreSQL stored function to simulate transferring funds 
    between two accounts in a banking system. The function must follow proper validation, ensure data 
    integrity, and log transactions with a shared reference.

    Your function should be named:
    banking.transfer_funds(from_id INT, to_id INT, amount NUMERIC)

    The function must:

    - Prevent transfers to the same account
    - Ensure the transfer amount is greater than zero
    - Validate that both sender and recipient accounts exist
    - Prevent transfers if either account is marked as "frozen"
    - Ensure the sender has sufficient funds
    - Debit the sender and credit the recipient atomically
    - Log two transactions: a withdrawal and a deposit, both linked by the same UUID reference
    - Raise meaningful exceptions for all validation failures

    The function should perform all operations within a safe transactional context, maintaining 
    database consistency even in the event of failure.

    Notes:
    - In order to test you can mock some additional data in the tables that participates in this challenge.
    - Make sure of raising errors when they're present

    ERD:
    +---------------------+            +--------------------------+
    |     accounts        |            |      transactions        |
    +---------------------+            +--------------------------+
    | account_id (PK)     |<-----------| transaction_id (PK)      |
    | balance             |            | account_id (FK)          |
    | status              |            | amount                   |
    +---------------------+            | transaction_type         |
                                       | reference                |
                                       | transaction_date         |
                                       +--------------------------+
*/


create or replace function banking.transfer_funds(
    from_id int,
    to_id int,
    amount numeric
)
returns void
language plpgsql
as $$
declare
    sender_balance numeric(12, 2);
    sender_status text;
    recipient_status text;

    locked_account_id int;
    locked_accounts int := 0;

    transfer_reference uuid;
begin
    -- 1. prevent transfers to the same account
    if from_id = to_id then
        raise exception 'sender and recipient accounts must be different';
    end if;

    -- 2. validate transfer amount
    if amount is null or amount <= 0 then
        raise exception 'transfer amount must be greater than zero';
    end if;

    -- 3. lock both accounts in deterministic order
    for locked_account_id in
        select account_id
        from banking.accounts
        where account_id in (from_id, to_id)
        order by account_id
        for update
    loop
        locked_accounts := locked_accounts + 1;
    end loop;

    -- 4. validate that both accounts exist
    if locked_accounts <> 2 then
        raise exception 'both sender and recipient accounts must exist';
    end if;

    -- 5. get sender information
    select balance, status
    into sender_balance, sender_status
    from banking.accounts
    where account_id = from_id;

    -- 6. get recipient information
    select status
    into recipient_status
    from banking.accounts
    where account_id = to_id;

    -- 7. prevent transfers from/to frozen accounts
    if sender_status = 'frozen' then
        raise exception 'sender account % is frozen', from_id;
    end if;

    if recipient_status = 'frozen' then
        raise exception 'recipient account % is frozen', to_id;
    end if;

    -- 8. validate sufficient funds
    if sender_balance < amount then
        raise exception
            'insufficient funds in account %. available: %, requested: %',
            from_id,
            sender_balance,
            amount;
    end if;

    -- 9. generate one shared reference for both transactions
    transfer_reference := uuid_generate_v4();

    -- 10. debit sender
    update banking.accounts
    set balance = balance - amount
    where account_id = from_id;

    -- 11. credit recipient
    update banking.accounts
    set balance = balance + amount
    where account_id = to_id;

    -- 12. log withdrawal
    insert into banking.transactions (
        account_id,
        amount,
        transaction_type,
        reference
    )
    values (
        from_id,
        amount,
        'withdrawal',
        transfer_reference::text
    );

    -- 13. log deposit
    insert into banking.transactions (
        account_id,
        amount,
        transaction_type,
        reference
    )
    values (
        to_id,
        amount,
        'deposit',
        transfer_reference::text
    );
end;
$$;