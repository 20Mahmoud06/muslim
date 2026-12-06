package com.mahmoudsafa.prayer_reconciliation_lock;

/** Calls the success hook only after the exact owner's destroy call returns normally. */
public final class EngineDestroyCompletion {
    private EngineDestroyCompletion() {}

    public interface DestroyAction<T> {
        void destroy(T owner);
    }

    public interface SuccessAction<T> {
        void onSuccess(T owner);
    }

    public static <T> void destroyThenSignal(
            T owner,
            DestroyAction<T> destroyAction,
            SuccessAction<T> successAction) {
        destroyAction.destroy(owner);
        successAction.onSuccess(owner);
    }
}
