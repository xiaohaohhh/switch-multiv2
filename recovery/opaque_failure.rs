// SPDX-License-Identifier: AGPL-3.0-only

const MAX_RECOVERY_ATTEMPTS: u8 = 3;

#[derive(Clone, Copy)]
pub enum Failure<'a> {
    Http { status: u16, code: Option<&'a str> },
    Stream { code: Option<&'a str> },
}

#[derive(Default)]
pub struct RecoveryBudget {
    reserved: u8,
}

impl RecoveryBudget {
    pub fn reserve(&mut self, failure: Failure<'_>) -> bool {
        let supported = matches!(
            failure,
            Failure::Http {
                status: 400 | 422,
                code: Some("invalid_encrypted_content")
                    | Some("encrypted_function_output_invalid")
            } | Failure::Stream {
                code: Some("invalid_encrypted_content")
                    | Some("encrypted_function_output_invalid")
            }
        );
        if !supported || self.reserved >= MAX_RECOVERY_ATTEMPTS {
            return false;
        }
        self.reserved += 1;
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn http_and_stream_failures_share_a_request_budget() {
        let mut budget = RecoveryBudget::default();
        assert!(budget.reserve(Failure::Http {
            status: 400,
            code: Some("invalid_encrypted_content"),
        }));
        assert!(budget.reserve(Failure::Stream {
            code: Some("invalid_encrypted_content"),
        }));
        assert!(budget.reserve(Failure::Http {
            status: 422,
            code: Some("invalid_encrypted_content"),
        }));
        assert!(!budget.reserve(Failure::Stream {
            code: Some("invalid_encrypted_content"),
        }));
    }

    #[test]
    fn unrelated_failures_never_reserve_a_retry() {
        let mut budget = RecoveryBudget::default();
        for status in [200, 401, 403, 404, 429, 500, 503] {
            assert!(!budget.reserve(Failure::Http {
                status,
                code: Some("invalid_encrypted_content"),
            }));
        }
        for code in [
            None,
            Some("rate_limit_exceeded"),
            Some("invalid_api_key"),
            Some("model_not_found"),
            Some("stream_incomplete"),
            Some("foreign_compaction_checkpoint"),
            Some("wrapped: invalid_encrypted_content"),
        ] {
            assert!(!budget.reserve(Failure::Stream { code }));
        }
        let mut function_output_budget = RecoveryBudget::default();
        for _ in 0..3 {
            assert!(function_output_budget.reserve(Failure::Stream {
                code: Some("encrypted_function_output_invalid"),
            }));
        }
        assert!(!function_output_budget.reserve(Failure::Stream {
            code: Some("encrypted_function_output_invalid"),
        }));
        for _ in 0..3 {
            assert!(budget.reserve(Failure::Stream {
                code: Some("invalid_encrypted_content"),
            }));
        }
    }
}
