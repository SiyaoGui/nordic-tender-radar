# 表结构

由 `SCHEMA_OUT=supabase/SCHEMA.md pnpm db:test` 从迁移后的数据库生成，不手改。

### agreements

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| deal_id | uuid |  | → deals |
| template | text |  | → agreement_templates |
| receiver_company_id | uuid |  | → companies |
| commission_terms | jsonb | 是 |  |
| payment_due_days | integer |  |  |
| locale | text |  |  |
| clauses | jsonb |  |  |
| created_by | uuid | 是 | → users |
| poster_accepted_at | timestamptz | 是 |  |
| poster_accepted_by | uuid | 是 | → users |
| receiver_accepted_at | timestamptz | 是 |  |
| receiver_accepted_by | uuid | 是 | → users |
| created_at | timestamptz |  |  |

行级安全策略：agreements_select (SELECT)

### categories

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| slug | text |  |  |
| parent_id | uuid | 是 | → categories |
| name | jsonb |  |  |
| pricing_unit | text |  |  |
| field_template | jsonb |  |  |
| sort_order | integer |  |  |
| is_active | boolean |  |  |
| created_at | timestamptz |  |  |

行级安全策略：categories_select (SELECT)

### companies

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| cvr | text |  |  |
| name | text |  |  |
| address | text | 是 |  |
| postcode | text | 是 |  |
| city | text | 是 |  |
| location | geography | 是 |  |
| service_postcodes | text[] |  |  |
| cvr_industry_code | text | 是 |  |
| category_ids | uuid[] |  |  |
| founded_on | date | 是 |  |
| moms_registered | boolean |  |  |
| verification_status | verification_status |  |  |
| verified_at | timestamptz | 是 |  |
| insurance_document_path | text | 是 |  |
| insurance_valid_until | date | 是 |  |
| stripe_account_id | text | 是 |  |
| logo_path | text | 是 |  |
| created_at | timestamptz |  |  |
| updated_at | timestamptz |  |  |

行级安全策略：companies_select_member (SELECT), companies_select_public (SELECT), companies_update_manager (UPDATE)

### conversation_members

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| conversation_id | uuid |  | 主键 → conversations |
| user_id | uuid |  | 主键 → users |
| company_id | uuid |  | → companies |
| unread_count | integer |  |  |
| last_read_at | timestamptz | 是 |  |
| is_assigned | boolean |  |  |
| created_at | timestamptz |  |  |

行级安全策略：conversation_members_select (SELECT), conversation_members_update_self (UPDATE)

### conversations

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| company_a_id | uuid |  | → companies |
| company_b_id | uuid |  | → companies |
| last_message_at | timestamptz | 是 |  |
| last_message_preview | text | 是 |  |
| created_at | timestamptz |  |  |

行级安全策略：conversations_select (SELECT)

### deal_events

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | bigint |  | 主键 |
| deal_id | uuid |  | → deals |
| actor_user_id | uuid | 是 | → users |
| actor_company_id | uuid | 是 | → companies |
| acting_as | text |  |  |
| action | text |  |  |
| from_status | deal_status | 是 |  |
| to_status | deal_status | 是 |  |
| payload | jsonb |  |  |
| created_at | timestamptz |  |  |

行级安全策略：deal_events_select (SELECT)

### deal_transitions

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| from_status | deal_status |  | 主键 |
| to_status | deal_status |  | 主键 |
| action | text |  |  |
| actors | text[] |  |  |
| member_roles | text[] |  |  |
| guards | text[] |  |  |
| system_guards | text[] |  |  |

行级安全策略：deal_transitions_select (SELECT)

### deals

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| post_id | uuid |  | → posts |
| type | post_type |  | → posts |
| poster_company_id | uuid |  | → companies, posts |
| receiver_company_id | uuid |  | → companies |
| status | deal_status |  | → deal_end_reasons |
| end_reason | text | 是 | → deal_end_reasons |
| note | text | 是 |  |
| amount | numeric(12,2) | 是 |  |
| currency | char(3) |  |  |
| commission_terms | jsonb | 是 |  |
| scheduled_start | timestamptz | 是 |  |
| scheduled_end | timestamptz | 是 |  |
| completion_submitted_at | timestamptz | 是 |  |
| agreement_id | uuid | 是 | → agreements |
| status_changed_at | timestamptz |  |  |
| created_at | timestamptz |  |  |
| updated_at | timestamptz |  |  |

行级安全策略：deals_select (SELECT)

### invites

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| inviter_company_id | uuid |  | → companies |
| inviter_user_id | uuid | 是 | → users |
| code | text |  |  |
| source_post_id | uuid | 是 | → posts |
| accepted_company_id | uuid | 是 | → companies |
| accepted_user_id | uuid | 是 | → users |
| accepted_at | timestamptz | 是 |  |
| expires_at | timestamptz |  |  |
| created_at | timestamptz |  |  |

行级安全策略：invites_insert (INSERT), invites_select (SELECT)

### memberships

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| user_id | uuid |  | → users |
| company_id | uuid |  | → companies |
| role | member_role |  |  |
| created_at | timestamptz |  |  |

行级安全策略：memberships_delete (DELETE), memberships_select (SELECT), memberships_update (UPDATE)

### messages

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| conversation_id | uuid |  | → conversations |
| sender_user_id | uuid | 是 | → users |
| sender_company_id | uuid | 是 | → companies |
| kind | message_kind |  |  |
| body | text | 是 |  |
| attachment | jsonb | 是 |  |
| card_kind | card_kind | 是 |  |
| deal_id | uuid | 是 | → deals |
| quote_id | uuid | 是 | → quotes |
| created_at | timestamptz |  |  |

行级安全策略：messages_insert (INSERT), messages_select (SELECT)

### notifications

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| user_id | uuid |  | → users |
| kind | text |  |  |
| payload | jsonb |  |  |
| is_marketing | boolean |  |  |
| read_at | timestamptz | 是 |  |
| created_at | timestamptz |  |  |

行级安全策略：notifications_select (SELECT), notifications_update (UPDATE)

### platform_staff

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| user_id | uuid |  | 主键 → users |
| role | text |  |  |
| created_at | timestamptz |  |  |

行级安全策略：platform_staff_select_self (SELECT)

### post_private_fields

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| post_id | uuid |  | 主键 → posts |
| end_customer_name | text | 是 |  |
| end_customer_phone | text | 是 |  |
| end_customer_email | text | 是 |  |
| street_address | text | 是 |  |
| extra | jsonb |  |  |
| delete_after | date | 是 |  |
| created_at | timestamptz |  |  |
| updated_at | timestamptz |  |  |

行级安全策略：post_private_insert (INSERT), post_private_select (SELECT), post_private_update (UPDATE)

### posts

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| company_id | uuid |  | → companies |
| author_user_id | uuid | 是 | → users |
| type | post_type |  |  |
| category_id | uuid | 是 | → categories |
| title | text |  |  |
| description | text |  |  |
| public_fields | jsonb |  |  |
| photo_paths | text[] |  |  |
| region | text | 是 |  |
| postcode | text | 是 |  |
| location | geography | 是 |  |
| grid_location | geography | 是 |  |
| starts_on | date | 是 |  |
| ends_on | date | 是 |  |
| commission_terms | jsonb | 是 |  |
| budget_amount | numeric(12,2) | 是 |  |
| currency | char(3) |  |  |
| end_customer_consent | boolean |  |  |
| end_customer_consent_at | timestamptz | 是 |  |
| end_customer_consent_by | uuid | 是 | → users |
| status | post_status |  |  |
| interest_count | integer |  |  |
| published_at | timestamptz | 是 |  |
| created_at | timestamptz |  |  |
| updated_at | timestamptz |  |  |

行级安全策略：posts_insert (INSERT), posts_select_open (SELECT), posts_select_own (SELECT), posts_update (UPDATE)

### price_index

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| category_id | uuid |  | → categories |
| region | text |  |  |
| pricing_unit | text |  |  |
| month | date |  |  |
| median_price | numeric(12,2) |  |  |
| sample_size | integer |  |  |
| computed_at | timestamptz |  |  |

行级安全策略：price_index_select (SELECT)

### quotes

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| deal_id | uuid |  | → deals |
| issuer_company_id | uuid |  | → companies |
| parent_quote_id | uuid | 是 | → quotes |
| line_items | jsonb |  |  |
| subtotal | numeric(12,2) |  |  |
| moms_amount | numeric(12,2) |  |  |
| total | numeric(12,2) |  |  |
| currency | char(3) |  |  |
| valid_until | date | 是 |  |
| status | quote_status |  |  |
| created_by | uuid | 是 | → users |
| responded_at | timestamptz | 是 |  |
| created_at | timestamptz |  |  |

行级安全策略：quotes_select (SELECT)

### reviews

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| deal_id | uuid |  | → deals |
| reviewer_company_id | uuid |  | → companies |
| reviewee_company_id | uuid |  | → companies |
| reviewer_user_id | uuid | 是 | → users |
| score | smallint |  |  |
| body | text | 是 |  |
| created_at | timestamptz |  |  |

行级安全策略：reviews_insert (INSERT), reviews_select (SELECT)

### settlements

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| deal_id | uuid |  | → deals |
| payer_company_id | uuid |  | → companies |
| payee_company_id | uuid |  | → companies |
| commission_amount | numeric(12,2) |  |  |
| moms_amount | numeric(12,2) |  |  |
| platform_fee | numeric(12,2) |  |  |
| currency | char(3) |  |  |
| due_on | date |  |  |
| status | settlement_status |  |  |
| paid_at | timestamptz | 是 |  |
| payer_marked_paid_at | timestamptz | 是 |  |
| payer_marked_paid_by | uuid | 是 | → users |
| payment_reference | text | 是 |  |
| payee_confirmed_at | timestamptz | 是 |  |
| stripe_payment_intent_id | text | 是 |  |
| created_at | timestamptz |  |  |
| updated_at | timestamptz |  |  |

行级安全策略：settlements_select (SELECT)

### tender_signals

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 |
| source | tender_source |  |  |
| notice_number | text |  |  |
| notice_kind | tender_notice_kind |  |  |
| title | text |  |  |
| buyer_name | text | 是 |  |
| buyer_country | char(3) | 是 |  |
| winner_names | text[] |  |  |
| amount | numeric(16,2) | 是 |  |
| currency | char(3) | 是 |  |
| cpv_codes | text[] |  |  |
| nuts_codes | text[] |  |  |
| region | text | 是 |  |
| published_on | date | 是 |  |
| deadline_at | timestamptz | 是 |  |
| bids_received | integer | 是 |  |
| url | text | 是 |  |
| raw | jsonb | 是 |  |
| ingested_at | timestamptz |  |  |

行级安全策略：tender_signals_select (SELECT)

### trust_scores

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| company_id | uuid |  | 主键 → companies |
| metrics | jsonb |  |  |
| score | numeric(5,2) |  |  |
| computed_at | timestamptz |  |  |

行级安全策略：trust_scores_select (SELECT)

### users

| 列 | 类型 | 可空 | 说明 |
| --- | --- | --- | --- |
| id | uuid |  | 主键 → users |
| display_name | text |  |  |
| locale | text |  |  |
| login_method | text |  |  |
| marketing_opt_in_at | timestamptz | 是 |  |
| created_at | timestamptz |  |  |
| updated_at | timestamptz |  |  |

行级安全策略：users_select (SELECT), users_update_self (UPDATE)

