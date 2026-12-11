
1.实现新账户费率的月结费用计算逻辑—后端
PD-3157    https://qbitnetwork.atlassian.net/jira/browse/PD-3266
https://github.com/PalmDrive/qbit-assets/pull/8098

2.月结账单里的低消费用计算取值逻辑修改—后端
PD-3157   https://qbitnetwork.atlassian.net/browse/PD-3783
https://github.com/PalmDrive/qbit-assets/pull/8133

3.caas月结特殊费率处理
3557
实现 decline fee monthly 月结计费逻辑
新增月结费用 clearing 入库记录
https://qbitnetwork.atlassian.net/browse/PD-3580
https://qbitnetwork.atlassian.net/browse/PD-3579

https://github.com/PalmDrive/qbit-assets/pull/8134

4.月账单交易明细数据取新费率系统新表交易
PD-3675   https://qbitnetwork.atlassian.net/browse/PD-4098

https://github.com/PalmDrive/qbit-assets/pull/8135

合伙人三期
1.合伙人消费的返现要查询的是他下面所有的客户(类似于api 客户要包含他的子户根据 api_account_relation)的净消费
  合伙人净消费查询
2.合伙人子户的返现配置费率不能高于合伙人的配置



        COALESCE(SUM(bb.m_int_decline_count * 0.3), 0) AS mastercard_international_decline_fee,


quantum_card_api_customer_bill
