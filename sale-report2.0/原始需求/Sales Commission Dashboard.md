# Sales Commission Dashboard

## Sprint22

## 整体UI以及逻辑重构

[Interlace\_Sales\_Dashboard\_Prototype\_V2\.html](图片和附件/Interlace_Sales_Dashboard_Prototype_V2.html)

## 页面权限：

Finance Adjustments: 财务，BI

Overview , Performance trends , Customers : 财务，BI , 销售

### 1\.所有页面涉及到毛利拆分的暂不用做

![image\.png](图片和附件/image%202.png)

### 2\.所有页面涉及实体卡数量统计暂不用做环比

![image\.png](图片和附件/image.png)

### 3\.所有页面涉及period去掉

![image\.png](图片和附件/image%207.png)

### 4\.Finance Adjustments

#### ①去掉review功能，填写好之后直接就是Approved状态

![image\.png](图片和附件/image%209.png)

#### 
②增加update功能支持实时修改

![image\.png](图片和附件/image%208.png)

#### ③新增上传excel的按钮，字段与New adjustment功能保持一致

![image\.png](图片和附件/image%2010.png)

#### ④调整类型枚举再加一个

Customer  Rebate

![image\.png](图片和附件/image%203.png)

#### ⑤新增CHANNEL下拉框:

只需要在PRODUCT选Card时，再显示CHANNEL下拉框 ，只需要IQ, BB, BZ这3个选项

![image\.png](图片和附件/image%2011.png)



指标定义：

GP Margin = Gross Profit / Effective Revenue

Illustrative commission rate : 提成/毛利 ，   算出最终的提成和毛利之后再反向计算

Global Payouts ：是统一付款中单独拆分出来的全球账户付款的部分 ， 成本从每笔中计入

Global Account：只计算入金手续费和换汇手续费，成本根据账户均摊

Collected\-linked ： 销售应收收入 ， 已收的部分

Uncollected\-linked ：销售应收收入 ， 未收的部分

Unbilled ： 没发账单的金额 ， 月账单在没有发账单给客户之前都统计在这里， 在账单正式出来之前用预估表，正式出来之后用正式表

Billed \& unpaid：发了账单还未付的金额 ， 在发邮寄给客户之后，Unbilled的数据就流转到这里

of which overdue ：超过结算时间还未付的金额 ， 当月账单在20号之后还未结算的金额，从Billed \& unpaid流转到这里

projected payout：下个月的总提成

Pending collection：当前月份将未收到的部分全部收到之后的提成

Revenue collection · current cohort：  Collected\-linked / Total









## Sprint20

## 1\.增加指标含义提示

![image\.png](图片和附件/image%205.png)

参考样式：

![image\.png](图片和附件/image%201.png)



文案：



TOTAL GENERATED PERFORMANCE  =  Processing Fees Revenue \+  Past\-Due Invoices Revenue \+  Billing \& Declines Revenue



EFFECTIVE REVENUE = TOTAL GENERATED PERFORMANCE \- Customer Cashback \- Collection Cashback \- Partner Cashback



GROSS PROFIT =  EFFECTIVE REVENUE \- Cogs



PROJECTED COMMISSION =   GROSS PROFIT \*  Commision  Rate







## 2\.筛选支持选择整个部门 / 组

![image\.png](图片和附件/image%206.png)

## 3\.Total generated performance逻辑更新

![image\.png](图片和附件/image%204.png)

Total generated performance = 总收入

为确保历史导出的数据不变， 历史快照数据收入字段为空







## Sprint19

### 新增导出明细

根据不同部门导出不同明细数据



1\.海外销售2部

|客户名称|销售|毛利|费率|提成|
|---|---|---|---|---|
||||||
||||||
||||||
||||||
||||||
||||||
||||||



2\.其他部门

导出分4个sheet页:

量子卡\(能算到具体渠道\) ，全球账户 ， 加密资产 ， API\(只算无渠道的API实收收入\) 

|客户名称|销售|渠道|有效收入|成本|毛利|激活时间|激活天数|费率|提成|
|---|---|---|---|---|---|---|---|---|---|
|||||||||||
|||||||||||
|||||||||||
|||||||||||
|||||||||||
|||||||||||





Sprint13:

UI页面：

[Sales dashboard](https://axss9gjoff.feishu.cn/wiki/ScWnwKt7YiNvDzkGJ2KcJpN0nkh?from=from_copylink)

|## 数据规则||
|---|---|
|数据维度|量子卡，全球账户：客户\-销售\-渠道（关于渠道描述补充在数仓文档里\)<br>其他模块： 客户\-销售|
|时间维度|月|
|运行时间|暂定每月8号运行代码数据入库，之后不再变动，确保回头看数据是不变的|

# 指标定义:

|**指标名**|**销售部门**|**计算公式**|**备注**|
|---|---|---|---|
|Real\-time processing<br>|销售一部，销售二部 , 销售四部<br>|量子卡收入（需要按渠道拆分，充值手续费需按consumption amount拆分到各个渠道 ，排除实体卡的邮寄费，月账单）\+全球账户收入（入金，付款，汇差）<br>|1、全球账户收入（入金，付款，汇差）\- 可以拆分渠道 @张皓然<br>2、量子卡收入 \-渠道拆分 @张皓然<br>|
||海外销售一部 ， 海外销售二部<br>|量子卡收入（需要按渠道拆分，充值手续费需按consumption amount拆分到各个渠道 ，排除实体卡的邮寄费，月账单）\+全球账户收入（入金，付款，汇差） \+加密账户收入（承兑）\+粒子理财收入<br>|1、量子卡收入 \-渠道拆分 @张皓然<br>2、全球账户收入（入金，付款，汇差）@张皓然<br>3、加密账户收入（承兑）@张皓然<br>4、粒子理财收入  @张皓然|
|Effective Revenue<br>@张皓然|销售一部，销售二部, 销售四部 , 海外销售一部  , 海外销售二部|Real\-time processing \-  client Rebate<br>|全量（量子卡 \+ 加密账户 \+ 全球账户）<br>@张皓然<br>client Rebate:其中会有滞后产生的返现数据，比如6月返现在10号甚至20号才生成，为避免因为8号跑数据导致的数据遗漏，统一用上月9号\-本月8号作为返现的时间范围|
|Gross Profit<br>@江星|销售一部，销售二部, 销售四部,海外销售一部|Effective Revenue \- COGS（排除实体卡部分\)<br>（最后当月总计算出来单模块毛利为负就为0 ，量子卡模块需要按渠道拆分为负就为0， 就是单客户不影响其他客户）<br><br>无特殊处理的则与核心数据看板一致|特殊处理: <br>①实体卡制卡费毛利 ， QI卡/张 ：\(实际收到的制卡费 \- 4 \) \* 0\.15  ），海外销售2部毛利*不算*实体卡）<br><br>②海外销售一部加密承兑成本为： fee\>0 , \(original\_amount \* usd\_rate\) \*  0\.09%|
||海外销售二部<br>|Effective Revenue \- COGS（排除实体卡部分\)<br>（单客户算出来是多少就是多少，客户之间能互相影响）<br><br>无特殊处理的则与核心数据看板一致|特殊处理: <br>海外销售二部加密承兑成本为： \(original\_amount \* usd\_rate\) \*  0\.09%<br>|
|Regular billing \& conditional  declined fees<br>@张皓然<br>|销售一部，销售二部, 销售四部 ,海外销售一部 , 海外销售二部<br>|所有当月账单金额\( 排除低消，KYC手续费）<br>|API客户账单\-一次性API费（应收）\+<br>API客户账单\-月度API费（应收）\+<br>API客户账单\-月结手续费（应收）\+<br>API客户账单\-月结FX手续费（应收）\+<br>@张皓然<br>|
|Past due Invoice<br>@张皓然<br>|销售一部，销售二部,销售四部 , 海外销售一部 , 海外销售二部<br>|历史所有月账单在当月实际收到的金额\( 排除低消，KYC手续费）<br>历史所有月指所有在当月前的月账单（不包含当月）<br>|手续费项同Regular billing \& conditional  declined fees ， 但需要按本月实际收到的钱来拆分@张皓然|
|Commision<br>@江星|销售一部，销售二部, 销售四部，海外销售一部<br>|Gross Profit \* Commision  Rate\(对应不同的活跃天数,  具体参考下图 , 如果未激活则按对应的最高一档计算\)<br>最后当月总计算出来为负就为0 ， 单客户不影响其他客户<br>|各模块对应各模块的费率 （ API客户账单\-月结手续费（应收）按量子卡的费率 ， 活跃天数也按量子卡的活跃天数计算规则 ， 其他按API费用规则）<br>|
||海外销售二部<br>|Gross Profit \* Rate\(对应直邀客户和非直邀客户\)<br>直邀客户：0\.2<br>非直邀客户：0\.1|直邀客户： 客户邀请码和销售的邀请码一致<br>非直邀客户： 客户邀请码和销售的邀请码不一致或为空等其他一切不满足一致的条件<br>（特殊处理  id=’0aa5962b\-cecd\-43d1\-974e\-ac181f1403e9‘  Aliniex UAB当销售为 'salesId' ='1ca4e51c\-b57a\-497d\-a5e4\-166d29ac2709' Rob 时，算直邀 ）|

Ep:

API账单实际收到的钱：目前拆分为三部分

API月结手续费 ，API月费 ， API一次性手续费   ， 其中API月费，API一次性手续费直接乘相关的提成费率就行，不参于渠道毛利之间的计算 ,  API月结手续费和real\_time的提成费率一致



real\_time \+ API月结手续费 \-  COGS \- 返现 = 毛利

在页面上展示是完全拆分的：real\_time和API账单的



假设：

100 \+ 100 \- 150 \- 100 = \-50

当毛利\<=0:

real\_time : 0

API账单 : 0 \(再根据来源不同划分到Regular billing \& conditional  declined fees和Past due Invoice



200 \+ 100 \- 150 \- 100 = 50

当毛利\>0\(根据占比来拆分\):

real\_time : \+16\.66

API账单 : \+33\.33 \(再根据来源不同划分到Regular billing \& conditional  declined fees和Past due Invoice





# Commision  Rate:

适用范围: 

销售一部，销售二部 , 销售四部 ，海外销售一部

|Product|Commission Base|0 \- 180 days|181\-365 days|366\-1095 days|活跃天数取值<br>|
|---|---|---|---|---|---|
|量子卡 \- 各类手续费，虚拟卡或实体卡卡费，卡活跃月费<br>|产品毛利<br>|12\.00%|6\.00%|3\.60%|下个月第一天 \- 客户量子卡激活时间<br>Ep: 客户量子卡激活时间是2\.01<br>算4月的收入，就用5\.01 \- 2\.01 <br>算5月的收入，就用6\.01 \-2\.01<br>各项业务激活时间计算参考 dim\_account|
|加密账户 \- 承兑|产品毛利|12\.00%|6\.00%|3\.60%|下个月第一天 \- 客户加密激活时间|
|全球账户 \- payin, payout, fx|产品毛利|12\.00%|6\.00%|3\.60%|下个月第一天 \- 客户全球账户激活时间|
|粒子理财|产品毛利|20\.00%|6\.00%|3\.60%|下个月第一天 \- 粒子理财激活时间|
|收单|产品毛利|12\.00%|6\.00%|3\.60%|暂无销售先不管|
|ScanToPay|产品毛利|12\.00%|6\.00%|3\.60%|暂无销售先不管|
|API 费用 \- 一次性合规 \& 接入费，卡面设计费，白标系统部署费|实际收费<br>|15\.00%<br>|15\.00%<br>|15\.00%<br>|下个月第一天 \- API上线时间<br>|
|API 费用 \- 月费（技术服务费）|实际收费<br>|10\.00%<br>|10\.00%|0\.00%|下个月第一天 \- API上线时间|









