// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title RentChain: rental deposit escrow with on-chain deduction reasons
/// @notice The tenant's security deposit is held by this contract, not by the landlord.
///         The landlord can only release it by stating a reason, which is stored on-chain
///         permanently, and the tenant can dispute any deduction on-chain.
contract RentChain {
    enum Status { Pending, Active, Disputed, Completed }

    struct Agreement {
        uint256 id;
        address payable landlord;
        address payable tenant;
        uint256 monthlyRent;      // wei
        uint256 depositAmount;    // wei
        uint256 durationMonths;
        uint256 startDate;        // set when the deposit is paid
        uint256 depositBalance;   // wei currently held in escrow
        uint256 totalRentPaid;    // wei
        Status status;
    }

    struct RentPayment {
        uint256 amount;
        uint256 timestamp;
        bool late;
    }

    struct Deduction {
        uint256 amount;
        string reason;
        bool disputed;
        string disputeReason;
    }

    uint256 public agreementCount;

    mapping(uint256 => Agreement) private agreements;
    mapping(uint256 => RentPayment[]) private rentPayments;
    mapping(uint256 => Deduction[]) private deductions;
    mapping(uint256 => uint256) private amountReturned;

    event AgreementCreated(uint256 indexed id, address indexed landlord, address indexed tenant,
                           uint256 monthlyRent, uint256 depositAmount, uint256 durationMonths);
    event DepositPaid(uint256 indexed id, uint256 amount);
    event RentPaid(uint256 indexed id, uint256 amount, bool late);
    event DepositReleased(uint256 indexed id, uint256 deducted, uint256 returned, string reason);
    event DeductionDisputed(uint256 indexed id, uint256 deductionIndex, string disputeReason);

    modifier exists(uint256 _id) {
        require(_id > 0 && _id <= agreementCount, "Agreement does not exist");
        _;
    }

    modifier onlyLandlord(uint256 _id) {
        require(msg.sender == agreements[_id].landlord, "Only the landlord can call this function");
        _;
    }

    modifier onlyTenant(uint256 _id) {
        require(msg.sender == agreements[_id].tenant, "Only the tenant can call this function");
        _;
    }

    /// @notice Landlord sets the terms. Status starts as Pending until the deposit is paid.
    function createAgreement(
        address payable _tenant,
        uint256 _monthlyRent,
        uint256 _depositAmount,
        uint256 _durationMonths
    ) external returns (uint256) {
        require(_tenant != address(0), "Tenant address is not valid");
        require(_tenant != msg.sender, "Landlord and tenant cannot be the same person");
        require(_monthlyRent > 0, "Monthly rent must be greater than zero");
        require(_depositAmount > 0, "Deposit must be greater than zero");
        require(_durationMonths > 0, "Duration must be at least one month");

        agreementCount++;
        agreements[agreementCount] = Agreement({
            id: agreementCount,
            landlord: payable(msg.sender),
            tenant: _tenant,
            monthlyRent: _monthlyRent,
            depositAmount: _depositAmount,
            durationMonths: _durationMonths,
            startDate: 0,
            depositBalance: 0,
            totalRentPaid: 0,
            status: Status.Pending
        });

        emit AgreementCreated(agreementCount, msg.sender, _tenant, _monthlyRent, _depositAmount, _durationMonths);
        return agreementCount;
    }

    /// @notice Tenant sends the exact deposit. It stays locked in this contract (escrow).
    function payDeposit(uint256 _id) external payable exists(_id) onlyTenant(_id) {
        Agreement storage a = agreements[_id];
        require(a.status == Status.Pending, "Deposit has already been paid");
        require(msg.value == a.depositAmount, "The amount sent does not match the required deposit");

        a.depositBalance = msg.value;
        a.startDate = block.timestamp;
        a.status = Status.Active;

        emit DepositPaid(_id, msg.value);
    }

    /// @notice Tenant pays one month of rent. It goes straight to the landlord and is logged with a late flag.
    function payRent(uint256 _id) external payable exists(_id) onlyTenant(_id) {
        Agreement storage a = agreements[_id];
        require(a.status == Status.Active, "Agreement is not active");
        require(msg.value == a.monthlyRent, "The amount sent does not match the monthly rent");
        require(rentPayments[_id].length < a.durationMonths, "All rent payments have been made");

        // Payment n is due at the end of month n of the lease.
        uint256 dueDate = a.startDate + (rentPayments[_id].length + 1) * 30 days;
        bool late = block.timestamp > dueDate;

        rentPayments[_id].push(RentPayment({ amount: msg.value, timestamp: block.timestamp, late: late }));
        a.totalRentPaid += msg.value;

        (bool ok, ) = a.landlord.call{ value: msg.value }("");
        require(ok, "Rent transfer to landlord failed");

        emit RentPaid(_id, msg.value, late);
    }

    /// @notice Core function. The landlord releases the deposit and must give a reason,
    ///         even when nothing is deducted. Any deduction is stored on-chain with its reason.
    function deductAndRelease(uint256 _id, uint256 _deductionAmount, string calldata _reason)
        external
        exists(_id)
        onlyLandlord(_id)
    {
        Agreement storage a = agreements[_id];
        require(a.status == Status.Active, "Agreement is not active");
        require(bytes(_reason).length > 0, "A reason must be provided for any deduction");
        require(_deductionAmount <= a.depositBalance, "Deduction exceeds the deposit held");

        uint256 toTenant = a.depositBalance - _deductionAmount;

        if (_deductionAmount > 0) {
            deductions[_id].push(Deduction({
                amount: _deductionAmount,
                reason: _reason,
                disputed: false,
                disputeReason: ""
            }));
        }

        // Update state before sending ETH.
        a.depositBalance = 0;
        a.status = Status.Completed;
        amountReturned[_id] = toTenant;

        if (_deductionAmount > 0) {
            (bool okL, ) = a.landlord.call{ value: _deductionAmount }("");
            require(okL, "Transfer to landlord failed");
        }
        if (toTenant > 0) {
            (bool okT, ) = a.tenant.call{ value: toTenant }("");
            require(okT, "Transfer to tenant failed");
        }

        emit DepositReleased(_id, _deductionAmount, toTenant, _reason);
    }

    /// @notice Tenant disputes a deduction. The dispute reason is stored next to the landlord's reason.
    function disputeDeduction(uint256 _id, uint256 _deductionIndex, string calldata _disputeReason)
        external
        exists(_id)
        onlyTenant(_id)
    {
        require(_deductionIndex < deductions[_id].length, "Deduction does not exist");
        require(bytes(_disputeReason).length > 0, "A dispute reason must be provided");

        Deduction storage d = deductions[_id][_deductionIndex];
        require(!d.disputed, "This deduction has already been disputed");

        d.disputed = true;
        d.disputeReason = _disputeReason;
        agreements[_id].status = Status.Disputed;

        emit DeductionDisputed(_id, _deductionIndex, _disputeReason);
    }

    // ----- View functions (free to call) -----

    function getAgreement(uint256 _id) external view exists(_id) returns (Agreement memory) {
        return agreements[_id];
    }

    function getRentPayments(uint256 _id) external view exists(_id) returns (RentPayment[] memory) {
        return rentPayments[_id];
    }

    /// @notice Full deposit breakdown: anyone can check how the deposit was handled.
    function getDepositStatement(uint256 _id)
        external
        view
        exists(_id)
        returns (
            uint256 originalDeposit,
            uint256 totalDeducted,
            uint256 returnedToTenant,
            uint256 currentBalance,
            Deduction[] memory allDeductions
        )
    {
        Agreement storage a = agreements[_id];
        Deduction[] storage ds = deductions[_id];
        for (uint256 i = 0; i < ds.length; i++) {
            totalDeducted += ds[i].amount;
        }
        return (a.depositAmount, totalDeducted, amountReturned[_id], a.depositBalance, ds);
    }
}
