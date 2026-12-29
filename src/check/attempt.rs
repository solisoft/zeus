//! `try`, with its `catch` and its `finally`.

use std::collections::HashMap;

use super::Checker;
use super::blocks::Give;
use super::parallel::leaves;
use crate::ast::*;
use crate::diag::Diag;
use crate::ir::*;

impl Checker<'_> {
    pub fn attempt(&mut self, s: &Stmt) -> TStmt {
        let StmtKind::Try { body, catch, finally } = &s.kind else { unreachable!("the caller looked") };
        let Some(last) = finally else { return self.caught(s) };
        if let Some((word, at)) = last.iter().find_map(|s| leaves(s, &["break", "next"])) {
            let msg = format!("`{word}` cannot leave a `finally`: the error that brought here would be lost");
            self.err(Diag::new("E0206", at, msg).help("put it after the `end` of the `try`"));
        }
        // It also runs after an error, so what the lines above assign may be
        // assigned, or not.
        let before = self.known.clone();
        self.forget(body);
        self.forget(catch.as_ref().map_or(&[], |(_, b)| b));
        let failed = std::mem::replace(&mut self.known, before);
        let (body, own) = self.protected(|c| match catch {
            Some(_) => vec![c.caught(s)],
            None => c.block(body),
        });
        let after = std::mem::replace(&mut self.known, failed);
        let then = After::Finally(self.block(last));
        self.known = after;
        self.forget(last);
        TStmt::Try(Box::new(Try { body, own, then, span: s.span }))
    }

    /// The `try` without its `finally`.
    fn caught(&mut self, s: &Stmt) -> TStmt {
        let StmtKind::Try { body, catch: Some((name, handler)), .. } = &s.kind else {
            unreachable!("the parser wants a `catch` or a `finally`")
        };
        let before = self.known.clone();
        self.forget(body);
        let failed = std::mem::replace(&mut self.known, before);
        let (body, own) = self.protected(|c| c.block(body));
        let after = std::mem::replace(&mut self.known, failed);

        self.scopes.push(HashMap::new());
        let error = name.as_ref().map(|(n, at)| self.bind(n, *at, Ty::Str, self.fresh(), SetBy::Program));
        self.effects.allocates |= error.is_some();
        let handler = match &handler[..] {
            // `save(x) rescue nil`, when nothing wants a value.
            [Stmt { kind: StmtKind::Expr(Expr { kind: ExprKind::Nil, .. }), .. }] => Vec::new(),
            b => self.block(b),
        };
        self.scopes.pop();
        self.either((&body, after), &handler);
        TStmt::Try(Box::new(Try { body, own, then: After::Catch(error, handler), span: s.span }))
    }

    /// What an error can stop, and the variables that nothing else uses.
    fn protected(&mut self, check: impl FnOnce(&mut Self) -> Vec<TStmt>) -> (Vec<TStmt>, Vec<usize>) {
        let first = self.vars.len();
        let body = check(self);
        // The variable that gets the value of the `try` can be made inside.
        let given = match &self.give {
            Some(Give::Var { var, .. } | Give::Choice { var, .. }) => *var,
            _ => None,
        };
        (body, (first..self.vars.len()).filter(|v| Some(*v) != given).collect())
    }
}
