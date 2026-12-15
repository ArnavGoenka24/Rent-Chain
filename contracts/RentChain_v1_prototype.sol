// SPDX-License-Identifier: MIT
pragma solidity ^0.8.0;

contract RentChain {

    // ENUMS & STRUCTS 

    enum AgreementStatus { Pending, Active, Completed }

    struct Agreement {
        address payable landlord;
        address payable tenant;
        uint256 monthlyRent;       // in wei
        uint256 depositAmount;     // in wei
        uint256 startDate;
        uint256 durationMonths;
        AgreementStatus status;
        uint256 depositBalance;
        uint256 totalRentPaid;
    }

    struct RentPayment {
        uint256 amount;
        uint256 timestamp;
    }

    // STATE VARIABLES 

    uint256 public agreementCount;
    mapping(uint256 => Agreement) public agreements;
    mapping(uint256 => RentPayment[]) public rentPayments;

    // EVENTS 

    event AgreementCreated(uint256 agreementId, address landlord, address tenant);
    event DepositPaid(uint256 agreementId, uint256 amount);
    event RentPaid(uint256 agreementId, uint256 amount, uint256 timestamp);
    event DepositReleased(uint256 agreementId, uint256 amountReturned);

    // MODIFIERS

    modifier onlyLandlord(uint256 _id) {
        require(msg.sender == agreements[_id].landlord, "Only landlord can call this");
        _;
    }

    modifier onlyTenant(uint256 _id) {
        require(msg.sender == agreements[_id].tenant, "Only tenant can call this");
        _;
    }

    modifier agreementExists(uint256 _id) {
        require(_id > 0 && _id <= agreementCount, "Agreement does not exist");
        _;
    }

    // FUNCTIONS 

    /*
      Step 1.Landlord creates the rental agreement:Defines tenant address, monthly rent, deposit, and duration
     */
    function createAgreement(
        address payable _tenant,
        uint256 _monthlyRent,
        uint256 _depositAmount,
        uint256 _durationMonths
    ) external returns (uint256) {
        require(_tenant != address(0), "Invalid tenant address");
        require(_monthlyRent > 0, "Rent must be greater than 0");
        require(_depositAmount > 0, "Deposit must be greater than 0");
        require(_durationMonths > 0, "Duration must be greater than 0");

        agreementCount++;

        agreements[agreementCount] = Agreement({
            landlord: payable(msg.sender),
            tenant: _tenant,
            monthlyRent: _monthlyRent,
            depositAmount: _depositAmount,
            startDate: 0,
            durationMonths: _durationMonths,
            status: AgreementStatus.Pending,
            depositBalance: 0,
            totalRentPaid: 0
        });

        emit AgreementCreated(agreementCount, msg.sender, _tenant);
        return agreementCount;
    }

    /*
     Step 2: Tenant pays the security deposit: This activates the agreement — deposit is held in the contract (escrow)
     */
    function payDeposit(uint256 _id) 
        external 
        payable 
        agreementExists(_id) 
        onlyTenant(_id) 
    {
        Agreement storage a = agreements[_id];
        require(a.status == AgreementStatus.Pending, "Agreement is not pending");
        require(msg.value == a.depositAmount, "Incorrect deposit amount");

        a.depositBalance = msg.value;
        a.startDate = block.timestamp;
        a.status = AgreementStatus.Active;

        emit DepositPaid(_id, msg.value);
    }

    /*
     Step 3: Tenant pays monthly rent: Rent is transferred directly to landlord and logged on-chain
     */
    function payRent(uint256 _id) 
        external 
        payable 
        agreementExists(_id) 
        onlyTenant(_id) 
    {
        Agreement storage a = agreements[_id];
        require(a.status == AgreementStatus.Active, "Agreement is not active");
        require(msg.value == a.monthlyRent, "Incorrect rent amount");

        a.totalRentPaid += msg.value;

        rentPayments[_id].push(RentPayment({
            amount: msg.value,
            timestamp: block.timestamp
        }));

        // Rent goes directly to landlord
        (bool sent, ) = a.landlord.call{value: msg.value}("");
        require(sent, "Rent transfer failed");

        emit RentPaid(_id, msg.value, block.timestamp);
    }

    /*
       Step 4: Landlord releases deposit back to tenant:
            Can release full or partial amount
            Remaining deposit (if any) stays in contract as deduction
     */
    function releaseDeposit(uint256 _id, uint256 _returnAmount) 
        external 
        agreementExists(_id) 
        onlyLandlord(_id) 
    {
        Agreement storage a = agreements[_id];
        require(a.status == AgreementStatus.Active, "Agreement is not active");
        require(_returnAmount <= a.depositBalance, "Amount exceeds deposit balance");

        a.depositBalance -= _returnAmount;
        (bool sent, ) = a.tenant.call{value: _returnAmount}("");
        require(sent, "Deposit return failed");

        // If full deposit returned, mark as completed
        if (a.depositBalance == 0) {
            a.status = AgreementStatus.Completed;
        }

        emit DepositReleased(_id, _returnAmount);
    }

    // VIEW FUNCTIONS

    function getAgreement(uint256 _id) 
        external 
        view 
        agreementExists(_id) 
        returns (Agreement memory) 
    {
        return agreements[_id];
    }

    function getRentPayments(uint256 _id) 
        external 
        view 
        agreementExists(_id) 
        returns (RentPayment[] memory) 
    {
        return rentPayments[_id];
    }

    function getDepositBalance(uint256 _id) 
        external 
        view 
        agreementExists(_id) 
        returns (uint256) 
    {
        return agreements[_id].depositBalance;
    }
}