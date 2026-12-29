-- Confirming a follow request failed with "permission denied for table follows":
-- 20261021151226 revoked UPDATE from `authenticated`, and the follow requests
-- migration added the update policy without giving the privilege back.
--
-- Only `status` is granted. The policy "Athletes confirm their follow requests"
-- and the follows_guard_update trigger still limit this to the followed athlete
-- turning pending into accepted.
grant update (status) on public.follows to authenticated;
